import Foundation

enum LinkError: LocalizedError {
    case registry, identity, stream, unavailable, invalid
    var errorDescription: String? {
        switch self {
        case .registry: "Inbox address not found"
        case .identity: "Could not verify the Inbox server"
        case .stream: "Event stream interrupted"
        case .unavailable: "Inbox server unreachable"
        case .invalid: "Incompatible Inbox response"
        }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// The stream is a signal, not the database. Re-read the authoritative list after an
/// event, a reconnect, or a quiet interval. No notification text is taken from SSE.
struct InboxAPI: Sendable {
    static let registry = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        ".plannotator/inbox/inbox.json")
    let endpoint: Endpoint

    static func local(at registry: URL) throws -> Self {
        guard let data = try? Data(contentsOf: registry),
            let endpoint = try? JSONDecoder().decode(Endpoint.self, from: data)
        else { throw LinkError.registry }
        return Self(endpoint: endpoint)
    }
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 45  // upstream sends a ping every 15 seconds
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private func request(_ path: String, timeout: TimeInterval = 10, canonical: Bool = false) -> URLRequest {
        let host = canonical ? "localhost" : "127.0.0.1"
        return URLRequest(
            url: URL(string: "http://\(host):\(endpoint.port)/api/inbox/\(path)")!,
            cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    }

    private func get<T: Decodable>(_ path: String, timeout: TimeInterval = 10, canonical: Bool = false) async throws
        -> T
    {
        let (data, response) = try await Self.session.data(for: request(path, timeout: timeout, canonical: canonical))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LinkError.unavailable }
        guard let result = try? JSONDecoder().decode(T.self, from: data) else { throw LinkError.invalid }
        return result
    }

    func verify() async throws {
        struct Health: Decodable {
            let app: String
            let ok: Bool
            let serverSession: String
        }
        // The native API uses IPv4; WebKit opens localhost and may prefer IPv6.
        for canonical in [false, true] {
            let health: Health = try await get("health", timeout: 3, canonical: canonical)
            guard health.ok, health.app == "plannotator-inbox", health.serverSession == endpoint.serverSession else {
                throw LinkError.identity
            }
        }
    }

    func snapshot() async throws -> Snapshot {
        let value: Snapshot = try await get("threads?archived=exclude&machines=1")
        guard value.serverSession == endpoint.serverSession else { throw LinkError.identity }
        return value
    }

    func listen(_ update: @MainActor @Sendable (Snapshot) -> Void) async throws {
        let initial = try await snapshot()
        try Task.checkCancellation()
        await update(initial)
        for try await _ in changes(since: initial.cursor) {
            // Coalesce bursts while still draining SSE, including during a slow list read.
            try await Task.sleep(for: .milliseconds(200))
            let next = try await snapshot()
            try Task.checkCancellation()
            await update(next)
        }
        throw LinkError.stream
    }

    // Only local records carry an SSE id. Linked records and changes to a peer's
    // cached list arrive without one, even when the local cursor never changes.
    private func changes(since cursor: Int) -> AsyncThrowingStream<Void, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { output in
            let reader = Task {
                do {
                    let (bytes, response) = try await Self.session.bytes(
                        for: request("events?cursor=\(cursor)&machines=1", timeout: 45))
                    defer { bytes.task.cancel() }
                    guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType == "text/event-stream"
                    else { throw LinkError.stream }
                    var refresh = ContinuousClock.now.advanced(by: .seconds(90))
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        switch line {
                        case "event: record", "event: machine", "event: machines", "event: pins", "event: snoozes",
                            "event: deliveries", "event: priority":
                            break
                        default: if ContinuousClock.now < refresh { continue }
                        }
                        output.yield(())
                        refresh = ContinuousClock.now.advanced(by: .seconds(90))
                    }
                    output.finish(throwing: LinkError.stream)
                } catch { output.finish(throwing: error) }
            }
            output.onTermination = { _ in reader.cancel() }
        }
    }
}

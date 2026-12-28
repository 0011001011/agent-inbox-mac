import AppKit
import WebKit

@main
@MainActor
struct Smoke {
    enum Failure: Error {
        case timeout(String)
        case duplicate, view, expectedQuestion
    }
    static let root = URL(fileURLWithPath: CommandLine.arguments[1])

    static func main() {
        let app = NSApplication.shared
        let registry = root.appendingPathComponent("Local/store/inbox/inbox.json")
        let suite = "com.sofian.AgentInboxLab.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let hub = Hub(registry: registry, defaults: defaults)
        let delegate = Application(hub: hub)
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            do {
                try await check(delegate)
                print("PASS: close → SSE → notification route → WKWebView → reconnect")
                try Data().write(to: root.appendingPathComponent("success"))
            } catch { print("FAIL:", error, hub.failure ?? "", hub.webError ?? "") }
            defaults.removePersistentDomain(forName: suite)
            app.terminate(nil)
        }
        withExtendedLifetime(delegate) { app.run() }
    }

    static func wait(_ step: String, _ condition: () async throws -> Bool) async throws {
        for _ in 0..<160 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure.timeout(step)
    }

    static func capture(_ view: NSView, _ name: String) throws {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.view }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent(name))
    }

    static func check(_ delegate: Application) async throws {
        let hub = delegate.hub
        try await wait("initial list") { hub.page != nil && hub.onlineCount == 3 && delegate.window.isVisible }
        var received = [Item]()
        hub.post = { item in received.append(item) }
        guard let web = hub.page?.web, let local = hub.page?.endpoint else { throw Failure.view }
        try await wait("unified document") { !web.isLoading && web.url?.port == local.port }
        delegate.window.performClose(nil)
        try await wait("window closed") { !delegate.window.isVisible }
        try Data().write(to: root.appendingPathComponent("closed"))
        try await wait("alert after closing") { received.count >= 2 }
        guard !delegate.window.isVisible, let item = received.first(where: { $0.urgency == .stopped }) else {
            print("kinds:", received.map(\.urgency))
            throw Failure.expectedQuestion
        }
        print("background events", received.map(\.urgency))
        guard item.machineName == "Alpha", received.count == 2, hub.items.count == 2 else { throw Failure.duplicate }
        hub.showQueue()
        try await Task.sleep(for: .milliseconds(400))
        try capture(delegate.window.contentView!, "dashboard.png")
        delegate.window.performClose(nil)
        let request = Alerts.request(for: item, redact: false)
        delegate.alerts.open?(Alerts.target(request.content.userInfo))
        try await wait("deep link") { delegate.window.isVisible && hub.page?.currentThread == item.destination.thread }
        guard hub.page?.web === web, web.url?.port == local.port else { throw Failure.view }
        try await wait("rendered thread") {
            let text = try await web.evaluateJavaScript("document.body?.innerText || ''") as? String ?? ""
            return text.contains("keep the original price")
        }
        print("WebKit: thread content verified")
        let snapshot = try await web.takeSnapshot(configuration: nil)
        try snapshot.tiffRepresentation?.write(to: root.appendingPathComponent("web.tiff"))
        let browserPermission = try await web.evaluateJavaScript("typeof window.Notification") as? String
        guard browserPermission == "undefined" else { throw Failure.view }
        hub.connect()
        try await Task.sleep(for: .milliseconds(500))
        guard hub.page?.web === web else { throw Failure.view }
        hub.showQueue()
        try await Task.sleep(for: .milliseconds(250))
        guard let plan = received.first(where: { $0.urgency == .plan }), plan.machineName == "Beta" else {
            throw Failure.expectedQuestion
        }
        let planRequest = Alerts.request(for: plan, redact: true)
        delegate.alerts.open?(Alerts.target(planRequest.content.userInfo))
        try await wait("second thread") {
            let text = try await web.evaluateJavaScript("document.body?.innerText || ''") as? String ?? ""
            return hub.page?.web === web && hub.page?.currentThread == plan.destination.thread
                && web.url?.port == local.port && text.contains("List current rates")
        }
        hub.showInbox()
        try await wait("unfiltered merged list") {
            let text = try await web.evaluateJavaScript("document.body?.innerText || ''") as? String ?? ""
            return hub.page?.currentThread == nil && text.contains("Booking price")
                && text.contains("Booking migration")
        }
        print("WebKit: two hosts, one local document, back to the unified list")
        delegate.window.performClose(nil)
        try Data().write(to: root.appendingPathComponent("offline"))
        try await wait("Alpha offline") {
            hub.onlineCount == 2 && hub.machines.contains { $0.name == "Alpha" && !$0.ready }
        }
        try Data().write(to: root.appendingPathComponent("two"))
        try await wait("Beta while Alpha offline") { received.count >= 3 }
        guard received.last?.machineName == "Beta", hub.onlineCount == 2 else { throw Failure.view }
        try Data().write(to: root.appendingPathComponent("reconnect"))
        try await wait("Alpha reconnected") { hub.onlineCount == 3 }
        guard hub.page?.web === web, received.count == 3 else { throw Failure.duplicate }
        print("Beta stayed online while Alpha was offline; all three reconnected without duplicates")
        let previous = hub.page?.endpoint
        try Data().write(to: root.appendingPathComponent("restart"))
        try await wait("server restarted") {
            guard let endpoint = hub.page?.endpoint else { return false }
            return endpoint != previous && hub.onlineCount == 3 && received.count >= 4
        }
        try await Task.sleep(for: .milliseconds(600))
        guard !delegate.window.isVisible, received.count == 4, received.last?.urgency == .news,
            received.last?.machineName == "Local"
        else {
            throw Failure.duplicate
        }
        print("Reconnected after restart without duplicates")
    }
}

import Foundation

/// Local Plannotator names the owner of every row. Names can change or collide;
/// notification identifiers and preferences follow Inbox IDs, never host names.
struct Machine: Decodable, Equatable, Identifiable {
    let id: String
    let name: String
    let isLocal: Bool
    let state: String
    let listCursor: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, state
        case isLocal = "self"
        case listCursor = "list_cursor"
    }

    var label: String { name.singleLine }
    var ready: Bool { state == "online" && (isLocal || listCursor != nil) }
    var status: String {
        if ready { return "Connected" }
        switch state {
        case "connecting", "online": return "Connecting…"
        case "needs_update": return "Update required"
        default: return "Offline"
        }
    }
}

/// The port and the session nonce are enough. Never copy the local API token.
struct Endpoint: Decodable, Equatable {
    let port: Int
    let serverSession: String

    init(port: Int, serverSession: String) throws {
        guard (1024...65535).contains(port), !serverSession.isEmpty else { throw LinkError.registry }
        self.port = port
        self.serverSession = serverSession
    }

    init(from decoder: Decoder) throws {
        enum Key: CodingKey { case port, serverSession }
        let c = try decoder.container(keyedBy: Key.self)
        try self.init(
            port: c.decode(Int.self, forKey: .port), serverSession: c.decode(String.self, forKey: .serverSession))
    }

    var base: URL { URL(string: "http://localhost:\(port)/")! }
    func allows(_ url: URL) -> Bool {
        url.scheme == "http" && url.host == "localhost" && url.port == port && url.user == nil && url.password == nil
    }
}

struct Destination: Identifiable, Hashable {
    let machine: String
    let thread: String
    var id: String { "\(machine).\(thread)" }

    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 160
            && value.utf8.allSatisfy({
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
            })
    }

    init?(machine: String, thread: String) {
        guard machine.hasPrefix("ibx_"), Self.validID(machine), Self.validID(thread) else { return nil }
        self.machine = machine
        self.thread = thread
    }

    func url(at endpoint: Endpoint) -> URL {
        var components = URLComponents(url: endpoint.base, resolvingAgainstBaseURL: false)!
        components.fragment = "thread=\(thread)"
        return components.url!
    }
}

enum Urgency: Int, Codable, CaseIterable {
    case stopped, holding, plan, question, news
    var title: String {
        switch self {
        case .stopped: "Agent blocked"
        case .holding: "Work on hold"
        case .plan: "Plan awaiting review"
        case .question: "Decision needed"
        case .news: "New message"
        }
    }
    var icon: String {
        switch self {
        case .stopped: "exclamationmark.octagon.fill"
        case .holding: "pause.circle.fill"
        case .plan: "list.bullet.clipboard.fill"
        case .question: "questionmark.bubble.fill"
        case .news: "envelope.fill"
        }
    }
}

struct Item: Identifiable, Equatable {
    let destination: Destination
    let machineName: String
    let project: String
    let title: String
    let urgency: Urgency
    let date: String
    var id: String { destination.id }

    static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.urgency != rhs.urgency { return lhs.urgency.rawValue < rhs.urgency.rawValue }
        if lhs.date != rhs.date { return lhs.date > rhs.date }
        return lhs.id < rhs.id
    }
}

/// Use Plannotator's own classification instead of parsing messages and decision blocks.
struct Snapshot: Decodable {
    let serverSession: String
    let cursor: Int
    let machines: [Machine]
    let sections: [Section]
    struct Section: Decodable {
        let id: String
        let threads: [Row]
    }
    struct Row: Decodable {
        struct Project: Decodable { let name: String }
        struct Snooze: Decodable { let until: String }
        let machine: String
        let threadID: String
        let subject: String?
        let threadName: String?
        let project: Project
        let lastAgentAt: String?
        let lastAt: String
        let lastAuthor: String
        let planWaiting: Bool?
        let unseen: Int
        let snoozed: Snooze?
        let resolvedAt: String?
        let backFromArchive: Bool?

        enum CodingKeys: String, CodingKey {
            case machine, subject, project, unseen, snoozed
            case threadID = "thread_id"
            case threadName = "thread_name"
            case lastAgentAt = "last_agent_at"
            case lastAt = "last_at"
            case lastAuthor = "last_author"
            case planWaiting = "plan_waiting"
            case resolvedAt = "resolved_at"
            case backFromArchive = "back_from_archive"
        }
    }

    func items(on machine: Machine) -> [Item] {
        var seen = Set<String>()
        var result = [Item]()
        for section in sections {
            for row in section.threads {
                guard row.machine == machine.id, row.snoozed == nil,
                    row.resolvedAt == nil || row.backFromArchive == true,
                    let destination = Destination(machine: machine.id, thread: row.threadID)
                else { continue }
                let kind: Urgency
                switch section.id {
                case "stopped": kind = .stopped
                case "holding": kind = .holding
                case "waiting": kind = row.planWaiting == true ? .plan : .question
                case "new" where row.unseen > 0 && row.lastAuthor == "agent": kind = .news
                default: continue
                }
                guard seen.insert(row.threadID).inserted else { continue }
                let title = [row.threadName, row.subject].compactMap { $0?.singleLine }.first { !$0.isEmpty }
                result.append(
                    Item(
                        destination: destination, machineName: machine.label, project: row.project.name.singleLine,
                        title: title ?? kind.title, urgency: kind, date: row.lastAgentAt ?? row.lastAt))
            }
        }
        return result.sorted(by: Item.ordered)
    }
}

extension String {
    fileprivate var singleLine: String {
        String(split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(180))
    }
}

/// No titles or message contents on disk. A successful first read is a silent baseline.
struct Ledger: Codable, Equatable {
    struct Stamp: Codable, Equatable {
        let date: String
        let priority: Urgency
    }
    var active: [String: Stamp]?

    struct Delta {
        let notify: [Item]
        let clear: [String]
    }

    mutating func receive(_ items: [Item], visible: Destination?, includeNews: Bool) -> Delta {
        var current = [String: Stamp]()
        var notify = [Item]()
        for item in items {
            current[item.id] = Stamp(date: item.date, priority: item.urgency)
            guard let previous = active, item.destination != visible, includeNews || item.urgency != .news else {
                continue
            }
            // Reading, marking, or answering a question can lower its priority; don't alert for that.
            if let old = previous[item.id], old.date == item.date && old.priority.rawValue <= item.urgency.rawValue {
                continue
            }
            notify.append(item)
        }
        let clear = (active ?? [:]).keys.filter { current[$0] == nil || $0 == visible?.id }
        active = current
        return Delta(notify: notify, clear: clear)
    }
}

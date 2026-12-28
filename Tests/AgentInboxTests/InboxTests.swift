import Foundation
import Testing
import UserNotifications

@testable import AgentInbox

private let local = Machine(id: "ibx_local", name: "Studio", isLocal: true, state: "online", listCursor: nil)
private let alpha = Machine(id: "ibx_alpha", name: "Alpha", isLocal: false, state: "online", listCursor: 1)
private let beta = Machine(id: "ibx_beta", name: "Beta", isLocal: false, state: "online", listCursor: 1)

private func item(_ urgency: Urgency = .question, _ date: String = "a", on machine: Machine = local) -> Item {
    Item(
        destination: Destination(machine: machine.id, thread: "msg_42")!, machineName: machine.label, project: "Project",
        title: "Private file",
        urgency: urgency, date: date)
}

@Test func localItemsUseTheConfiguredName() {
    #expect(item().machineName == "Studio")
}

@Test func onlyLocalValidatedAddresses() throws {
    let endpoint = try JSONDecoder().decode(
        Endpoint.self, from: Data(#"{"port":64299,"serverSession":"run","token":"not-for-the-app"}"#.utf8))
    let url = item().destination.url(at: endpoint)
    #expect(url.absoluteString == "http://localhost:64299/#thread=msg_42")
    #expect(endpoint.allows(url))
    for wrong in [
        "http://localhost:64200/", "file:///tmp/foo", "https://localhost:64299/", "http://localhost:64299@evil.org/",
        "http://a@localhost:64299/",
    ] {
        #expect(!endpoint.allows(URL(string: wrong)!))
    }
    #expect(throws: LinkError.self) { try Endpoint(port: 22, serverSession: "x") }
    #expect(throws: LinkError.self) { try Endpoint(port: 70000, serverSession: "x") }
    #expect(throws: LinkError.self) { try Endpoint(port: 2200, serverSession: "") }
    #expect(Destination(machine: local.id, thread: "msg_10&click=1") == nil)
    #expect(Alerts.target(["machine": "bad", "thread": "msg_1"]) == nil)
}

@Test func classifiesAsPlannotatorAndExcludesHiddenRows() throws {
    func section(_ name: String, _ id: String, _ extras: [String: Any] = [:]) -> [String: Any] {
        let row: [String: Any] = [
            "machine": alpha.id, "project": ["name": "Demo"], "subject": "My\n  choice", "thread_id": id, "unseen": 1,
            "last_author": "agent", "last_at": "2026-01-02T03:04:05.001Z",
        ]
        return ["id": name, "threads": [row.merging(extras) { _, rhs in rhs }]]
    }
    let sections = [
        section("waiting", "elsewhere", ["machine": beta.id]), section("new", "a"), section("quiet", "b"),
        section("waiting", "c", ["plan_waiting": true]),
        section("waiting", "d"), section("stopped", "e"), section("holding", "f"),
        section("waiting", "g", ["snoozed": ["until": "later"]]), section("stopped", "e"),
        section("new", "h", ["last_author": "person"]), section("new", "i", ["unseen": 0]),
        section("stopped", "j", ["resolved_at": "archived"]), section("sent", "k"),
        section("waiting", "l", ["resolved_at": "archived", "back_from_archive": true]),
    ]
    let json = try JSONSerialization.data(withJSONObject: [
        "serverSession": "x", "cursor": 4, "machines": [], "sections": sections,
    ])
    let rows = try JSONDecoder().decode(Snapshot.self, from: json).items(on: alpha)
    #expect(
        rows.map(\.id) == ["ibx_alpha.e", "ibx_alpha.f", "ibx_alpha.c", "ibx_alpha.d", "ibx_alpha.l", "ibx_alpha.a"])
    #expect(rows.map(\.urgency) == [.stopped, .holding, .plan, .question, .question, .news])
    #expect(rows.first?.title == "My choice")
}

@Test func silentFirstRunAndNoReplayAcrossRestart() throws {
    var ledger = Ledger()
    let first = item(.plan)
    #expect(ledger.receive([first], visible: nil, includeNews: true).notify.isEmpty)
    let data = try JSONEncoder().encode(ledger)
    #expect(!String(decoding: data, as: UTF8.self).contains(first.title))
    var restored = try JSONDecoder().decode(Ledger.self, from: data)
    #expect(restored.receive([first], visible: nil, includeNews: true).notify.isEmpty)
    let next = item(.plan, "b")
    #expect(restored.receive([next], visible: nil, includeNews: true).notify == [next])
    #expect(restored.receive([], visible: nil, includeNews: true).clear == [next.id])
}

@Test func visibleThreadNewsAndEscalation() {
    var ledger = Ledger()
    _ = ledger.receive([], visible: nil, includeNews: false)
    #expect(ledger.receive([item(.news)], visible: nil, includeNews: false).notify.isEmpty)
    #expect(ledger.receive([item(.question)], visible: nil, includeNews: false).notify.count == 1)
    #expect(ledger.receive([item(.stopped)], visible: item().destination, includeNews: true).notify.isEmpty)
    #expect(ledger.receive([item(.question)], visible: nil, includeNews: true).notify.isEmpty)
    #expect(
        ledger.receive([item(.question, "b")], visible: item(on: beta).destination, includeNews: false).notify.count
            == 1)
}

@MainActor @Test func nativeNotificationsAreGroupedByHostAndThread() {
    let a = Alerts.request(for: item(), redact: true)
    let b = Alerts.request(for: item(.news, "b"), redact: false)
    let c = Alerts.request(for: item(on: beta), redact: false)
    #expect(a.identifier == b.identifier)
    #expect(a.content.threadIdentifier == b.content.threadIdentifier)
    #expect(a.content.threadIdentifier != c.content.threadIdentifier)
    #expect(!a.content.body.contains("Private"))
    #expect(b.content.body.contains("Private"))
    #expect(a.content.sound != nil && b.content.sound == nil)
    #expect(Alerts.target(c.content.userInfo) == item(on: beta).destination)
}

@MainActor @Test func mergedInboxDoesNotClearAnOfflineLedgerOrReplayAnAlert() throws {
    let suite = "com.sofian.AgentInboxLab.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let hub = Hub(defaults: defaults)
    var notices = [Item]()
    var cleared = [String]()
    hub.post = { notices.append($0) }
    hub.clear = { cleared += $0 }
    // The local cursor stays constant even when remote agents send new messages.
    func list(_ cursor: Int?, state: String = "online", date: String? = nil) throws -> Snapshot {
        let peer: [String: Any] = [
            "id": alpha.id, "name": "Alpha", "self": false, "state": state,
            "list_cursor": cursor as Any,
        ]
        let machines = [["id": local.id, "name": local.name, "self": true, "state": "online"], peer]
        let rows: [[String: Any]] =
            date.map {
                [
                    [
                        "machine": alpha.id, "thread_id": "msg_1", "project": ["name": "Demo"], "last_author": "agent",
                        "last_at": $0, "unseen": 1,
                    ]
                ]
            } ?? []
        let data = try JSONSerialization.data(withJSONObject: [
            "serverSession": "test", "cursor": 7, "machines": machines,
            "sections": [["id": "waiting", "threads": rows]],
        ])
        return try JSONDecoder().decode(Snapshot.self, from: data)
    }
    hub.receive(try list(nil))
    #expect(hub.onlineCount == 1)
    hub.receive(try list(1, date: "a"))
    #expect(notices.isEmpty)  // real baseline is the first populated list, not the connecting peer
    hub.receive(try list(2, date: "b"))
    hub.receive(try list(2, date: "b"))
    #expect(notices.map(\.id) == ["ibx_alpha.msg_1"])
    #expect(hub.onlineCount == 2)
    hub.receive(try list(2, state: "offline", date: "b"))
    #expect(hub.items.count == 1 && hub.onlineCount == 1)
    hub.receive(try list(nil, state: "connecting"))
    hub.receive(try list(2, date: "b"))
    #expect(notices.count == 1 && cleared.isEmpty)
    hub.setAlerts(alpha, false)
    hub.receive(try list(3, date: "c"))
    #expect(hub.items.first?.date == "c" && notices.count == 1)
    hub.setAlerts(alpha, true)
    hub.receive(try list(3, date: "c"))
    #expect(notices.count == 1)
    hub.receive(try list(4))
    #expect(hub.items.isEmpty && cleared.last == "ibx_alpha.msg_1")
}

import AppKit
import Combine

@MainActor
final class Hub: ObservableObject {
    @Published private(set) var machines: [Machine] = []
    @Published private(set) var items: [Item] = []
    @Published private(set) var page: Browser?
    @Published private(set) var failure: String?
    @Published private(set) var showingQueue = false
    @Published var webError: String?
    @Published var settings = false
    @Published var includeNews: Bool { didSet { defaults.set(includeNews, forKey: "includeNews") } }
    @Published var redact: Bool { didSet { defaults.set(redact, forKey: "redact") } }
    @Published private var muted: Set<String> { didSet { defaults.set(Array(muted), forKey: "muted") } }
    var present: (() -> Void)?
    var updateBadge: ((Int) -> Void)?
    var frontmost: () -> Bool = { false }
    var post: ((Item) -> Void)?
    var clear: (([String]) -> Void)?
    private var monitor: Task<Void, Never>?
    private var ledgers = [String: Ledger]()
    private var pending: Destination?
    private let defaults: UserDefaults
    private let registry: URL

    init(registry: URL = InboxAPI.registry, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.registry = registry
        includeNews = defaults.object(forKey: "includeNews") as? Bool ?? true
        redact = defaults.bool(forKey: "redact")
        muted = Set(defaults.stringArray(forKey: "muted") ?? [])
    }

    var onlineCount: Int { failure == nil ? machines.filter(\.ready).count : 0 }
    func alertsEnabled(_ machine: Machine) -> Bool { !muted.contains(machine.id) }
    func setAlerts(_ machine: Machine, _ enabled: Bool) {
        if enabled {
            muted.remove(machine.id)
        } else {
            muted.insert(machine.id)
            clear?(items.filter { $0.destination.machine == machine.id }.map(\.id))
        }
    }

    func showQueue() {
        settings = false
        showingQueue = true
        present?()
    }

    func showInbox(_ target: Destination? = nil) {
        settings = false
        showingQueue = false
        if let target { clear?([target.id]) }
        pending = target
        if let page, failure == nil {
            page.show(target)
            pending = nil
        } else if failure != nil {
            connect()
        }
        present?()
    }

    func finish() { monitor?.cancel() }

    // Also used on wake. Renew only our stream, never a healthy web page or its draft.
    func connect() {
        finish()
        monitor = Task {
            var delay = 2
            while !Task.isCancelled {
                do {
                    let api = try InboxAPI.local(at: registry)
                    try await api.verify()
                    try Task.checkCancellation()
                    try await api.listen { [weak self] snapshot in
                        guard let self, !Task.isCancelled else { return }
                        self.attach(api.endpoint)
                        self.receive(snapshot)
                    }
                } catch {
                    if Task.isCancelled { return }
                    if failure == nil { delay = 2 }
                    failure = (error as? LinkError)?.errorDescription ?? "Connection interrupted"
                    try? await Task.sleep(for: .seconds(delay))
                    delay = min(delay * 2, 60)
                }
            }
        }
    }

    private func attach(_ endpoint: Endpoint) {
        if failure != nil { failure = nil }
        if let page, page.endpoint == endpoint {
            if let pending {
                page.show(pending)
                self.pending = nil
            }
            return
        }
        let browser = Browser(endpoint: endpoint)
        browser.onError = { [weak self] text in self?.webError = text }
        let previousThread = page?.currentThread
        page?.onError = nil
        page?.web.stopLoading()
        page = browser
        webError = nil
        browser.show(pending, restoring: previousThread)
        pending = nil
    }

    func receive(_ snapshot: Snapshot) {
        let visible = frontmost() && !settings && !showingQueue ? page?.currentThread : nil
        var next = [Item]()
        for machine in snapshot.machines {
            let rows = snapshot.items(on: machine)
            next += rows
            // Offline rows are a cache. In particular a fresh local service knows its
            // peers before their first list: an empty cache must not erase a ledger.
            guard machine.ready else { continue }
            let key = "ledger.\(machine.id)"
            var ledger =
                ledgers[machine.id] ?? defaults.data(forKey: key).flatMap {
                    try? JSONDecoder().decode(Ledger.self, from: $0)
                } ?? Ledger()
            let current = rows.first { $0.destination.thread == visible }?.destination
            let delta = ledger.receive(rows, visible: current, includeNews: includeNews)
            if !delta.clear.isEmpty { clear?(delta.clear) }
            if alertsEnabled(machine) { for item in delta.notify { post?(item) } }
            if ledgers[machine.id] != ledger {
                ledgers[machine.id] = ledger
                if let data = try? JSONEncoder().encode(ledger) { defaults.set(data, forKey: key) }
            }
        }
        let linked = Set(snapshot.machines.map(\.id))
        let removed = items.filter { !linked.contains($0.destination.machine) }
        if !removed.isEmpty { clear?(removed.map(\.id)) }
        if machines != snapshot.machines { machines = snapshot.machines }
        next.sort(by: Item.ordered)
        if items != next {
            items = next
            updateBadge?(next.count)
        }
    }
}

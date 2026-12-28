import AppKit
@preconcurrency import UserNotifications

@MainActor
final class Alerts: NSObject, UNUserNotificationCenterDelegate, ObservableObject {
    enum Permission { case checking, ask, allowed, denied }
    @Published var permission = Permission.checking
    @Published var error: String?
    var open: ((Destination?) -> Void)?
    private var waiting: [String: (Item, Bool)] = [:]
    private var center: UNUserNotificationCenter { .current() }

    func start() {
        center.delegate = self
        check()
    }

    func check() {
        Task {
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional: permission = .allowed
            case .notDetermined: permission = .ask
            default: permission = .denied
            }
            let pending = waiting
            waiting.removeAll()
            for (item, redact) in pending.values { deliver(item, redact: redact) }
        }
    }

    func authorize() {
        if permission == .denied {
            NSWorkspace.shared.open(
                URL(
                    string:
                        "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier!)"
                )!)
            return
        }
        Task {
            do {
                error = nil
                _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                check()
            } catch { self.error = error.localizedDescription }
        }
    }

    func deliver(_ item: Item, redact: Bool) {
        switch permission {
        case .checking: waiting[item.id] = (item, redact)
        case .allowed: send(item, redact: redact)
        case .ask, .denied: break
        }
    }

    func clear(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        for id in ids { waiting.removeValue(forKey: id) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    static func request(for item: Item?, redact: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        let key = item?.id ?? "agent-inbox-test"
        content.threadIdentifier = key
        if let item {
            let route = item.destination
            content.title = "\(item.machineName) · \(item.urgency.title)"
            content.body = redact ? "Open the thread in Agent Inbox" : "\(item.project) — \(item.title)"
            content.userInfo = ["machine": route.machine, "thread": route.thread]
            if item.urgency != .news { content.sound = .default }
        } else {
            content.title = "Agent Inbox · Test"
            content.body = "Native notifications are working. Click to open the queue."
            content.sound = .default
        }
        let trigger = item == nil ? UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false) : nil
        return UNNotificationRequest(identifier: key, content: content, trigger: trigger)
    }

    nonisolated static func target(_ info: [AnyHashable: Any]) -> Destination? {
        Destination(machine: info["machine"] as? String ?? "", thread: info["thread"] as? String ?? "")
    }

    func send(_ item: Item?, redact: Bool = false) {
        center.add(Self.request(for: item, redact: redact)) { [weak self] failure in
            if let message = failure?.localizedDescription {
                Task { @MainActor in self?.error = message }
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completion([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completion: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let route = Self.target(response.notification.request.content.userInfo)
            Task { @MainActor [weak self] in self?.open?(route) }
        }
        completion()
    }
}

import AppKit

@main
@MainActor
struct AgentInboxMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = Application(hub: Hub())
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

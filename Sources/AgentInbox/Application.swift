import AppKit
import SwiftUI

@MainActor
final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let hub: Hub
    let alerts = Alerts()
    init(hub: Hub) {
        self.hub = hub
        super.init()
    }

    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1130, height: 760),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered, defer: false)
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenus()
        window.title = "Agent Inbox"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: InboxWindow(hub: hub, alerts: alerts))
        window.center()
        window.setFrameAutosaveName("AgentInboxMain")
        hub.present = { [weak self] in self?.show() }
        hub.frontmost = { [weak self] in self?.window.isKeyWindow == true && NSApp.isActive }
        hub.updateBadge = { [weak self] count in
            NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil
            self?.status.button?.title = count > 0 ? " \(count)" : ""
        }
        hub.post = { [weak self] item in
            guard let self else { return }
            self.alerts.deliver(item, redact: self.hub.redact)
        }
        hub.clear = { [weak self] ids in self?.alerts.clear(ids) }
        alerts.open = { [weak self] destination in
            guard let self else { return }
            if let destination { self.hub.showInbox(destination) } else { self.hub.showQueue() }
        }
        alerts.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        hub.connect()
        show()
    }

    @objc private func wake() {
        hub.connect()
        alerts.check()
    }
    func applicationDidBecomeActive(_ notification: Notification) { alerts.check() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { hub.finish() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func showQueue() { hub.showQueue() }
    @objc private func showInbox() { hub.showInbox() }
    @objc private func showSettings() {
        show()
        hub.settings = true
    }
    @objc private func selectItem(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? Destination else { return }
        hub.showInbox(target)
    }

    private func configureMenus() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        let app = menu("Agent Inbox")
        app.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Agent Inbox", action: #selector(NSApp.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Agent Inbox", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        let edit = menu("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windowMenu = menu("Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Needs attention", action: #selector(showQueue), keyEquivalent: "0").target = self
        windowMenu.addItem(withTitle: "Inbox", action: #selector(showInbox), keyEquivalent: "1").target = self
        NSApp.mainMenu = bar
        status.button?.image = NSImage(systemSymbolName: "tray.full.fill", accessibilityDescription: "Agent Inbox")
        status.button?.imagePosition = .imageLeading
        status.button?.toolTip = "Agent Inbox"
        let popup = NSMenu()
        popup.delegate = self
        status.menu = popup
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let items = hub.items
        menu.addItem(withTitle: "Inbox", action: #selector(showInbox), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Needs attention (\(items.count))", action: #selector(showQueue), keyEquivalent: "").target =
            self
        for item in items.prefix(8) {
            let text = "\(item.machineName) · \(hub.redact ? item.urgency.title : item.title)"
            let row = menu.addItem(
                withTitle: String(text.prefix(56)), action: #selector(selectItem(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = item.destination
            row.image = NSImage(systemSymbolName: item.urgency.icon, accessibilityDescription: item.urgency.title)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Agent Inbox", action: #selector(NSApp.terminate(_:)), keyEquivalent: "")
    }
}

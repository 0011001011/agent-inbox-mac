import ServiceManagement
import SwiftUI

extension Urgency {
    fileprivate var tint: Color {
        switch self {
        case .stopped: .red
        case .holding: .orange
        case .plan: .purple
        case .question: .blue
        case .news: .secondary
        }
    }
}

extension View {
    fileprivate func inboxCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.09)))
    }
}

struct InboxWindow: View {
    @ObservedObject var hub: Hub
    @ObservedObject var alerts: Alerts

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    hub.showInbox()
                } label: {
                    Label("Inbox", systemImage: hub.showingQueue ? "tray" : "tray.fill")
                        .font(.headline).foregroundStyle(hub.showingQueue ? Color.primary : .accentColor)
                }.help("All projects and threads (⌘1)")
                Divider().frame(height: 18).padding(.horizontal, 6)
                Button {
                    hub.showQueue()
                } label: {
                    Label("Needs attention · \(hub.items.count)", systemImage: "checklist")
                        .font(.headline).foregroundStyle(hub.showingQueue ? Color.accentColor : .primary)
                }.help("Queue for all machines (⌘0)")
                Spacer()
                if alerts.permission == .ask || alerts.permission == .denied || alerts.error != nil {
                    Button {
                        if alerts.permission == .ask { alerts.authorize() } else { hub.settings = true }
                    } label: {
                        Label(
                            alerts.permission == .ask ? "Enable notifications" : "Notifications",
                            systemImage: "bell.badge"
                        )
                        .foregroundStyle(.tint)
                    }
                }
                if !hub.machines.isEmpty {
                    Button {
                        hub.settings = true
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(hub.onlineCount == hub.machines.count ? Color.green : .orange)
                                .frame(width: 7, height: 7)
                            Text("\(hub.onlineCount)/\(hub.machines.count) online").monospacedDigit()
                        }
                    }.help("Machine status and notification settings")
                }
                if !hub.showingQueue {
                    Button {
                        hub.webError = nil
                        if let page = hub.page, hub.failure == nil { page.web.reload() } else { hub.connect() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }.help("Reload Inbox")
                }
                Button {
                    hub.settings = true
                } label: {
                    Image(systemName: "gearshape").font(.system(size: 16)).frame(width: 32, height: 30).contentShape(
                        Rectangle())
                }.help("Settings (⌘,)")
            }.buttonStyle(.plain).padding(.leading, 92).padding(.trailing, 14).frame(height: 52).background(.bar)
            Divider()
            if hub.showingQueue {
                Dashboard(hub: hub)
            } else if let page = hub.page, hub.webError == nil {
                if let failure = hub.failure {
                    HStack {
                        Text(failure + " · Retrying automatically")
                        Button("Reconnect") { hub.connect() }
                    }.padding(8)
                }
                WebPane(page: page).id(ObjectIdentifier(page))
            } else {
                VStack(spacing: 15) {
                    if hub.webError == nil && hub.failure == nil { ProgressView().controlSize(.small) }
                    Text("Inbox").font(.title2.bold())
                    Text(hub.webError ?? hub.failure ?? "Connecting…").foregroundStyle(.secondary)
                    Button("Reconnect") {
                        hub.webError = nil
                        hub.page?.web.reload()
                        hub.connect()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(minWidth: 810, minHeight: 520).ignoresSafeArea(.container, edges: .top)
            .sheet(isPresented: $hub.settings) { Preferences(hub: hub, alerts: alerts) }
    }
}

private struct Dashboard: View {
    @ObservedObject var hub: Hub
    var body: some View {
        let online = hub.onlineCount == hub.machines.count && !hub.machines.isEmpty
        let items = hub.items
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("Needs attention").font(.system(size: 28, weight: .semibold))
                    Spacer()
                    Button("All threads") { hub.showInbox() }
                }
                if items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: online ? "tray" : "antenna.radiowaves.left.and.right")
                            .font(.system(size: 38)).foregroundStyle(.secondary)
                        Text(
                            online
                                ? "You're all caught up" : "No pending threads on connected machines"
                        ).font(.title3.weight(.medium))
                        Text("Open Inbox to see conversations from all machines.").foregroundStyle(
                            .secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 62)
                }
                ForEach(Urgency.allCases, id: \.self) { kind in
                    let rows = items.filter { $0.urgency == kind }
                    if !rows.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("\(kind.title) · \(rows.count)", systemImage: kind.icon).foregroundStyle(kind.tint)
                                .font(.headline)
                            LazyVStack(spacing: 0) {
                                ForEach(rows) { item in
                                    if item.id != rows.first?.id { Divider().padding(.horizontal, 16) }
                                    Button {
                                        hub.showInbox(item.destination)
                                    } label: {
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(item.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                                Text("\(item.project)  ·  \(item.machineName)").font(
                                                    .callout
                                                ).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            if hub.failure != nil
                                                || !hub.machines.contains(where: {
                                                    $0.id == item.destination.machine && $0.ready
                                                })
                                            {
                                                Text("Offline").foregroundStyle(.orange)
                                            } else if let date = try? Date(
                                                item.date,
                                                strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
                                            {
                                                Text(date, style: .relative).foregroundStyle(.secondary).font(.caption)
                                            }
                                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                        }.padding(.horizontal, 16).padding(.vertical, 13).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }.inboxCard()
                        }
                    }
                }
            }.frame(maxWidth: 880).padding(32).frame(maxWidth: .infinity)
        }.background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct Preferences: View {
    @ObservedObject var hub: Hub
    @ObservedObject var alerts: Alerts
    @State private var login = SMAppService.mainApp.status
    @State private var failure: String?
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("macOS notifications") {
                    if alerts.permission == .allowed {
                        HStack {
                            Button("Send a test in 5 seconds") {
                                alerts.error = nil
                                alerts.send(nil)
                                hub.settings = false
                            }
                            Spacer()
                            Text("You can close the window after starting the test.").foregroundStyle(.secondary)
                        }
                    } else {
                        Button(
                            alerts.permission == .denied
                                ? "Open notification settings…" : "Enable notifications…"
                        ) { alerts.authorize() }
                    }
                    Toggle("Include updates that don't need a decision (silent)", isOn: $hub.includeNews)
                    Toggle("Hide project names and subjects in notifications", isOn: $hub.redact)
                    if let error = alerts.error { Text(error).foregroundStyle(.red) }
                }
                Section("Notifications by machine") {
                    ForEach(hub.machines) { m in
                        HStack {
                            Label(m.label, systemImage: m.isLocal ? "laptopcomputer" : "server.rack")
                            Spacer()
                            Text(hub.failure == nil ? m.status : "Offline").foregroundStyle(.secondary)
                            Toggle(m.label, isOn: Binding(get: { hub.alertsEnabled(m) }, set: { hub.setAlerts(m, $0) }))
                                .labelsHidden().toggleStyle(.switch)
                        }
                    }
                    Text("Muted machines still appear in the Inbox.").font(.callout).foregroundStyle(
                        .secondary)
                }
                Section("Application") {
                    Toggle(
                        "Launch at login",
                        isOn: Binding(
                            get: { login == .enabled || login == .requiresApproval },
                            set: { enabled in
                                do {
                                    failure = nil
                                    if enabled {
                                        try SMAppService.mainApp.register()
                                    } else {
                                        try SMAppService.mainApp.unregister()
                                    }
                                } catch { failure = error.localizedDescription }
                                login = SMAppService.mainApp.status
                            }))
                    if login == .requiresApproval {
                        Button("Allow in System Settings…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    if let failure { Text(failure).foregroundStyle(.red) }
                    Text("⌘W closes the window without stopping alerts. ⌘Q quits the app.").font(.callout)
                        .foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Done") { hub.settings = false }.keyboardShortcut(.defaultAction)
            }.padding(15)
        }.frame(width: 535, height: 550)
    }
}

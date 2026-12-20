// Settings: protection level, per-app rules and the "who stole my focus" history.

import AppKit
import Charts
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum Theme {
    /// Keepfront's coral, a little deeper in light mode so text on it stays readable.
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.0, green: 0.48, blue: 0.35, alpha: 1)
            : NSColor(srgbRed: 0.86, green: 0.33, blue: 0.20, alpha: 1)
    })
    static let ink = Color(nsColor: NSColor(srgbRed: 0.11, green: 0.12, blue: 0.23, alpha: 1))
}

@MainActor @Observable
final class LoginItem {
    var enabled: Bool = SMAppService.mainApp.status == .enabled
    var needsApproval: Bool = SMAppService.mainApp.status == .requiresApproval
    var error: String?

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch {
            self.error = "macOS didn’t accept the change. You can add Keepfront in System Settings › General › Login Items."
        }
        read()
    }

    func read() {
        let status = SMAppService.mainApp.status
        enabled = status == .enabled || status == .requiresApproval
        needsApproval = status == .requiresApproval
    }
}

enum SettingsTab: String, Hashable { case general, apps, history }

@MainActor @Observable
final class SettingsState {
    var tab: SettingsTab = .general
    var hotkeyTaken = false
}

struct SettingsView: View {
    let engine: Engine
    let store: Store
    let updater: Updater
    let login: LoginItem
    @Bindable var state: SettingsState
    let quit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $state.tab) {
                Text("General").tag(SettingsTab.general)
                Text("Apps").tag(SettingsTab.apps)
                Text("History").tag(SettingsTab.history)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, 12)
            .padding(.bottom, 2)
            switch state.tab {
            case .general: GeneralPane(engine: engine, store: store, updater: updater, login: login, state: state, quit: quit)
            case .apps: AppsPane(engine: engine, store: store)
            case .history: HistoryPane(engine: engine, store: store)
            }
        }
        .frame(width: 560)
        .frame(minHeight: 560, idealHeight: 640)
        .tint(Theme.accent)
    }
}

// MARK: - General

struct GeneralPane: View {
    let engine: Engine
    @Bindable var store: Store
    @Bindable var updater: Updater
    @Bindable var login: LoginItem
    let state: SettingsState
    let quit: () -> Void

    var body: some View {
        Form {
            header
            if !engine.canRestore {
                Section {
                    Label {
                        Text("macOS didn’t let Keepfront switch you back just now, so it’s only telling you who tried. Keystrokes may have reached the other app. Try quitting and reopening Keepfront; if it keeps happening, please report it with your macOS version.")
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                }
            }
            if let error = store.fileError {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            }
            Section {
                Picker("Level", selection: $store.settings.level) {
                    ForEach(Level.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(store.settings.level.summary)
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                LabeledContent {
                    HStack {
                        Slider(value: $store.settings.typingWindow, in: Policy.typingRange, step: 0.5)
                            .frame(width: 200)
                            .accessibilityLabel("Typing window")
                            .accessibilityValue(String(format: "%.1f seconds", store.settings.typingWindow))
                        Text(String(format: "%.1f s", store.settings.typingWindow)).monospacedDigit().frame(width: 40, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                } label: {
                    Text("Typing means a key in the last")
                }
                .disabled(store.settings.level == .off)
            } header: {
                Text("Protection level")
            } footer: {
                Text("Password and permission prompts always come through. Clicks, ⌘-Tab, the Dock and launchers like Spotlight and Raycast always work.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("When an app is held back") {
                Toggle("Show the pill", isOn: Binding(get: { !store.settings.silent }, set: { store.settings.silent = !$0 }))
                Text(store.settings.silent ? "Silent: only a dot on the menu bar icon shows something was held back."
                     : "A small pill says who wanted your attention, then fades after a few seconds and leaves a dot on the menu bar icon.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Go shortcut \(GoShortcut.label)", isOn: $store.settings.hotkeyEnabled)
                if state.hotkeyTaken && store.settings.hotkeyEnabled {
                    Label("Another app already uses \(GoShortcut.label).", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange)
                }
                Stepper(value: Binding(get: { store.settings.flapLimit }, set: { engine.setFlapLimit($0) }), in: 2...30) {
                    Text("Suggest Never after \(store.settings.flapLimit) tries a minute")
                }
                Toggle("Show today’s count in the menu", isOn: $store.settings.showCount)
            }

            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { login.enabled }, set: { login.set($0) }))
                if login.needsApproval {
                    Text("Approve Keepfront in System Settings › General › Login Items.").font(.callout).foregroundStyle(.secondary)
                }
                if let error = login.error { Text(error).font(.callout).foregroundStyle(.orange) }
            }

            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $updater.automatic)
                HStack {
                    updateStatus
                    Spacer()
                    if updater.updateAvailable != nil {
                        Button("Release Notes") { updater.openReleasePage() }
                            .accessibilityLabel("Release Notes")
                            .accessibilityHint("Opens the release page on GitHub")
                        Button("Update") { updater.update() }.buttonStyle(.borderedProminent)
                            .accessibilityLabel("Update to version \(updater.updateAvailable?.description ?? "")")
                            .accessibilityHint("Downloads, checks and installs the update, then reopens Keepfront")
                    } else {
                        Button("Check Now") { updater.check() }.disabled(updater.state == .checking || updater.state == .downloading)
                            .accessibilityLabel("Check for Updates Now")
                            .accessibilityHint("Asks GitHub for the latest Keepfront release")
                    }
                }
                Text("The update check asks GitHub for the latest Keepfront release. It’s the only time Keepfront uses the network.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Link("Keepfront on GitHub", destination: URL(string: "https://github.com/runtuck/keepfront")!)
                    Spacer()
                    Button("Quit Keepfront", action: quit)
                }
            } footer: {
                Text("Keepfront \(updater.current.description) · Free and open source (MIT). No accounts, no tracking. Your rules and history stay on this Mac.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { login.read(); updater.checkOnOpen() }
    }

    private var header: some View {
        let status = ProtectionStatus.of(level: store.settings.level, pausedUntil: store.settings.pausedUntil, now: Date())
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keepfront").font(.system(size: 20, weight: .bold))
                    Text("Stops apps from stealing your keyboard focus, puts you back where you were, and tells you who tried.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(status.title).fontWeight(.semibold)
                    Text(status.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: status.isProtected ? "checkmark.shield.fill" : "shield.slash")
                    .foregroundStyle(status.isProtected ? Theme.accent : .secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var updateStatus: some View {
        switch updater.state {
        case .idle:
            Text(updater.idleSummary).foregroundStyle(.secondary)
        case .checking: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…") }
        case .upToDate: Label("Keepfront is up to date", systemImage: "checkmark.circle").foregroundStyle(.secondary)
        case .available(let v): Label("Version \(v.description) is available", systemImage: "arrow.down.circle.fill").foregroundStyle(Theme.accent)
        case .downloading: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Updating…") }
        case .failed(let message): Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).lineLimit(2)
        }
    }
}

// MARK: - Apps

struct AppsPane: View {
    let engine: Engine
    @Bindable var store: Store
    @State private var showBuiltIns = false

    var body: some View {
        Form {
            Section {
                if store.rules.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No app rules yet").font(.headline)
                        Text("Every app follows your protection level. Add an app here, or press Always Allow in the pill when one is held back.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                }
                ForEach(store.rules, id: \.app) { entry in
                    HStack(spacing: 10) {
                        AppIcon(key: entry.app).frame(width: 22, height: 22).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.name)
                            Text(entry.app.raw).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Picker("Rule for \(entry.name)", selection: Binding(get: { entry.rule }, set: { engine.setRule($0, for: entry.app, name: entry.name) })) {
                            ForEach(Rule.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                        Button { store.removeRule(entry.app) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Remove the rule for \(entry.name)")
                            .accessibilityLabel("Remove the rule for \(entry.name)")
                    }
                }
            } header: {
                HStack {
                    Text("App rules")
                    Spacer()
                    Menu("Add App") {
                        let apps = runningApps()
                        if apps.isEmpty { Text("No other apps are open") }
                        ForEach(apps, id: \.0) { key, name in
                            Button(name) { engine.setRule(.allow, for: key, name: name) }
                        }
                        Divider()
                        Button("Choose an App…") { choose() }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            } footer: {
                Text("Always allow: comes forward whenever it likes. Follow level: obeys your protection level. Never: only comes forward when you click it, ⌘-Tab to it or press \(GoShortcut.label).")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                DisclosureGroup("Always allowed by Keepfront", isExpanded: $showBuiltIns) {
                    Text("Launchers (Spotlight, Raycast, Alfred, LaunchBar and others), password and permission prompts (SecurityAgent, Touch ID, the login window), the Dock, Control Center and Keepfront itself.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func runningApps() -> [(AppKey, String)] {
        let ruled = Set(store.rules.map(\.app))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            .compactMap { app -> (AppKey, String)? in
                guard let key = Engine.key(of: app), !ruled.contains(key), BuiltIn.note(for: key) == nil else { return nil }
                return (key, Engine.name(of: app))
            }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url),
              let key = AppKey(bundleID: bundle.bundleIdentifier, path: url.path) else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        engine.setRule(.allow, for: key, name: name)
    }
}

// MARK: - History

struct HistoryPane: View {
    let engine: Engine
    @Bindable var store: Store
    @State private var blockedOnly = true
    @State private var confirmClear = false

    private var now: Date { Date() }

    var body: some View {
        let entries = store.history
        let today = HistoryMath.blockedCount(entries, since: HistoryMath.startOfToday(now))
        let week = HistoryMath.blockedCount(entries, since: HistoryMath.startOfWeek(now))
        let top = HistoryMath.topOffenders(entries, since: HistoryMath.startOfWeek(now))
        let shown = Array(entries.reversed().filter { !blockedOnly || $0.blocked }.prefix(300))

        Form {
            Section {
                HStack(spacing: 12) {
                    StatCard(value: today, label: "blocked today")
                    StatCard(value: week, label: "blocked in 7 days")
                    WeekChart(days: HistoryMath.dailyBlocks(entries, now: now))
                        .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64)
                }
            }
            Section("Top offenders this week") {
                if top.isEmpty {
                    Text("Nothing has tried to steal your focus this week.").foregroundStyle(.secondary)
                }
                ForEach(top, id: \.app) { o in
                    HStack(spacing: 10) {
                        AppIcon(key: o.app).frame(width: 20, height: 20).accessibilityHidden(true)
                        Text(o.name)
                        Spacer()
                        Text("\(o.count)").monospacedDigit().foregroundStyle(.secondary)
                            .accessibilityLabel("\(o.count) blocked")
                        Menu {
                            ForEach(Rule.allCases, id: \.self) { rule in
                                Button { engine.setRule(rule, for: o.app, name: o.name) } label: {
                                    if store.rule(for: o.app) == rule { Label(rule.title, systemImage: "checkmark") } else { Text(rule.title) }
                                }
                            }
                        } label: { Text(store.rule(for: o.app).title) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityLabel("Rule for \(o.name)")
                    }
                }
            }
            Section {
                if shown.isEmpty {
                    Text(blockedOnly ? "No blocked switches in the last 30 days." : "No switches recorded yet.").foregroundStyle(.secondary)
                }
                ForEach(shown) { e in
                    HStack(spacing: 10) {
                        Image(systemName: e.blocked ? "hand.raised.fill" : "checkmark.circle")
                            .foregroundStyle(e.blocked ? Theme.accent : .secondary)
                            .frame(width: 16)
                            .accessibilityLabel(e.blocked ? "Blocked" : "Allowed")
                        AppIcon(key: e.app).frame(width: 18, height: 18).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.name)
                            Text(e.from.map { "\(e.reasonLabel) · over \($0)" } ?? e.reasonLabel)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(e.date, format: Calendar.current.isDateInToday(e.date) ? .dateTime.hour().minute().second() : .dateTime.month(.abbreviated).day().hour().minute())
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                HStack {
                    Picker("Show", selection: $blockedOnly) {
                        Text("Blocked").tag(true)
                        Text("All switches").tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    Button("Export CSV…") { export() }.disabled(entries.isEmpty)
                    Button("Clear…") { confirmClear = true }.disabled(entries.isEmpty)
                }
            } footer: {
                Text("Kept for 30 days on this Mac only. Keepfront records which app tried to come forward and why, never what you type.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear the history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { store.clearHistory(); engine.recount() }
        } message: {
            Text("This removes every recorded switch. It can’t be undone.")
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let day = Date().formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "Keepfront history \(day).csv"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(HistoryMath.csv(store.history).utf8).write(to: url, options: .atomic)
        } catch {
            store.fileError = "Couldn’t export: \(error.localizedDescription)"
        }
    }
}

struct StatCard: View {
    let value: Int
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 110, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct WeekChart: View {
    let days: [(Date, Int)]

    var body: some View {
        Chart {
            ForEach(days, id: \.0) { day, count in
                BarMark(x: .value("Day", day, unit: .day), y: .value("Blocked", count))
                    .foregroundStyle(Theme.accent)
                    .cornerRadius(3)
            }
        }
        .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
        .chartYAxis(.hidden)
        .accessibilityLabel("Blocked switches per day, last 7 days")
        .accessibilityValue(days.map { "\($0.0.formatted(.dateTime.weekday(.wide))): \($0.1)" }.joined(separator: ", "))
    }
}

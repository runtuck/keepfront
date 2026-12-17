// Keepfront: stops apps from stealing keyboard focus, puts you back, and tells you who tried.

import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    // KEEPFRONT_DATA_DIR keeps test runs (Tools/Thief/FocusLab) away from your real settings and history.
    let store = Store(folder: Store.testFolder(from: ProcessInfo.processInfo.environment["KEEPFRONT_DATA_DIR"]))
    lazy var engine = Engine(store: store)
    lazy var updater = Updater(store: store)
    let login = LoginItem()
    let settingsState = SettingsState()
    private var statusItem: NSStatusItem!
    private var pill: PillController!
    private var hotkey: Hotkey!
    private var settingsWindow: NSWindow?
    private var signalSources: [DispatchSourceSignal] = []
    private var lastTick = 0
    private var hotkeyWanted: Bool?
    private var shownCount = 0
    /// A held-back app is waiting: the menu bar icon shows a dot until you open the menu or deal with it.
    private var unseen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "Keepfront"
        statusItem.behavior = []
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.setAccessibilityLabel("Keepfront")

        pill = PillController(engine: engine)
        hotkey = Hotkey { [weak self] in self?.goPressed() }
        engine.start()
        observe()
        refreshIcon()

        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }

        if !store.settings.onboarded {
            store.settings.onboarded = true
            showSettingsWhenNotFullScreen()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.stop()
        store.flushHistory()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(.general)
        return false
    }

    /// Re-runs whenever anything it reads changes (Observation), keeping the icon, shortcut and pill in step.
    private func observe() {
        withObservationTracking {
            _ = engine.attentionTick
            _ = engine.queue.items.count
            _ = engine.blockedToday
            _ = store.settings.level
            _ = store.settings.pausedUntil
            _ = store.settings.hotkeyEnabled
            _ = engine.canRestore
        } onChange: { [weak self] in
            DispatchQueue.main.async { [weak self] in
                self?.changed()
                self?.observe()
            }
        }
    }

    private func changed() {
        if hotkeyWanted != store.settings.hotkeyEnabled {
            hotkeyWanted = store.settings.hotkeyEnabled
            settingsState.hotkeyTaken = !hotkey.set(enabled: store.settings.hotkeyEnabled)
        }
        if engine.attentionTick != lastTick {
            lastTick = engine.attentionTick
            unseen = true
            // Over a full-screen app the pill stays away: the menu bar dot and History still record it.
            if !store.settings.silent && !WindowList.frontIsFullScreen() { pill.show() }
        } else if engine.queue.isEmpty {
            unseen = false
            pill.hide()
        } else if pill.isShowing && engine.queue.items.count != shownCount {
            pill.show(announce: false)
        }
        shownCount = engine.queue.items.count
        refreshIcon()
    }

    private func goPressed() {
        engine.go()
        if engine.queue.isEmpty { pill.hide() }
    }

    // MARK: Status item

    private enum IconState { case on, paused, off }

    private var iconState: IconState {
        if store.settings.level == .off { return .off }
        return engine.isPaused ? .paused : .on
    }

    private func refreshIcon() {
        guard let button = statusItem.button else { return }
        button.image = StatusIcon.image(state: iconState == .on ? "on" : iconState == .paused ? "paused" : "off",
                                        dot: unseen && !engine.queue.isEmpty)
        let level = store.settings.level.title
        var label: String
        switch iconState {
        case .on: label = "Keepfront, \(level)"
        case .paused: label = "Keepfront, paused"
        case .off: label = "Keepfront, off"
        }
        if !engine.queue.isEmpty { label += ", \(engine.queue.items.count) waiting" }
        button.setAccessibilityLabel(label)
        button.toolTip = label
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        unseen = false
        refreshIcon()

        let header: String
        switch iconState {
        case .on: header = "Keepfront is on · \(store.settings.level.title)"
        case .paused:
            let until = store.settings.pausedUntil.map { $0.formatted(date: Calendar.current.isDateInToday($0) ? .omitted : .abbreviated, time: .shortened) } ?? ""
            header = "Paused until \(until)"
        case .off: header = "Keepfront is off"
        }
        menu.addItem(disabled(header))
        if store.settings.showCount {
            let n = engine.blockedToday
            menu.addItem(item(n == 0 ? "Nothing blocked today" : n == 1 ? "1 blocked today" : "\(n) blocked today",
                              #selector(openHistory)))
        }
        if !engine.canRestore {
            menu.addItem(disabled("macOS refused to switch back: notify only"))
        }

        if !engine.queue.isEmpty {
            menu.addItem(.separator())
            menu.addItem(disabled("Wanted your attention"))
            for (i, a) in engine.queue.items.enumerated() {
                let mi = item(a.tries > 1 ? "\(a.name) (\(a.tries)×)" : a.name, #selector(goTo(_:)))
                mi.representedObject = a.key.raw
                mi.image = small(IconCache.icon(for: a.key, pid: a.pid))
                mi.toolTip = "Go to \(a.name). \(a.reason.label)."
                if i == 0 && store.settings.hotkeyEnabled { mi.keyEquivalent = " "; mi.keyEquivalentModifierMask = [.control, .option] }
                menu.addItem(mi)
            }
            menu.addItem(item("Dismiss All", #selector(dismissAll)))
        }

        menu.addItem(.separator())
        let levelItem = NSMenuItem(title: "Protection", action: nil, keyEquivalent: "")
        let levels = NSMenu()
        for l in Level.allCases {
            let mi = item(l.title, #selector(setLevel(_:)))
            mi.representedObject = l.rawValue
            mi.state = store.settings.level == l ? .on : .off
            mi.toolTip = l.summary
            levels.addItem(mi)
        }
        levelItem.submenu = levels
        menu.addItem(levelItem)

        if engine.isPaused {
            menu.addItem(item("Resume Protection", #selector(resume)))
        } else if store.settings.level != .off {
            let pauseItem = NSMenuItem(title: "Pause", action: nil, keyEquivalent: "")
            let pauses = NSMenu()
            for p in PauseChoice.allCases {
                let mi = item(p.title, #selector(pause(_:)))
                mi.representedObject = p.rawValue
                pauses.addItem(mi)
            }
            pauseItem.submenu = pauses
            menu.addItem(pauseItem)
        }

        let offenders = HistoryMath.topOffenders(store.history, since: HistoryMath.startOfWeek(Date()), limit: 3)
        if !offenders.isEmpty {
            menu.addItem(.separator())
            menu.addItem(disabled("Recent offenders"))
            for o in offenders {
                let mi = NSMenuItem(title: "\(o.name) · \(o.count)", action: nil, keyEquivalent: "")
                mi.image = small(IconCache.icon(for: o.app))
                let sub = NSMenu()
                let current = store.rule(for: o.app)
                for rule in Rule.allCases {
                    let r = item(rule.title, #selector(setRule(_:)))
                    r.representedObject = [o.app.raw, o.name, rule.rawValue]
                    r.state = current == rule ? .on : .off
                    sub.addItem(r)
                }
                mi.submenu = sub
                menu.addItem(mi)
            }
        }

        menu.addItem(.separator())
        menu.addItem(item("History…", #selector(openHistory)))
        let settings = item("Settings…", #selector(openSettings))
        settings.keyEquivalent = ","
        menu.addItem(settings)
        if let v = updater.updateAvailable {
            // One click: download, verify, swap in and relaunch. Settings shows progress and any problem.
            menu.addItem(item("Update to \(v.description) and Relaunch", #selector(installUpdate)))
            menu.addItem(item("What’s New in \(v.description)…", #selector(releaseNotes)))
        } else if updater.state == .downloading {
            let busy = item("Updating…", nil)
            busy.isEnabled = false
            menu.addItem(busy)
        } else {
            menu.addItem(item("Check for Updates…", #selector(checkUpdates)))
        }
        menu.addItem(.separator())
        let quit = item("Quit Keepfront", #selector(quitApp))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func item(_ title: String, _ action: Selector?) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
        mi.target = self
        return mi
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        mi.isEnabled = false
        return mi
    }

    private func small(_ image: NSImage) -> NSImage {
        let copy = image.copy() as! NSImage
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }

    @objc private func goTo(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        engine.go(AppKey(raw))
    }

    @objc private func dismissAll() { engine.dismissAll() }

    @objc private func setLevel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let l = Level(rawValue: raw) else { return }
        store.settings.level = l
    }

    @objc private func pause(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let p = PauseChoice(rawValue: raw) else { return }
        store.settings.pausedUntil = p.until(from: Date())
    }

    @objc private func resume() { store.settings.pausedUntil = nil }

    @objc private func setRule(_ sender: NSMenuItem) {
        guard let parts = sender.representedObject as? [String], parts.count == 3, let rule = Rule(rawValue: parts[2]) else { return }
        engine.setRule(rule, for: AppKey(parts[0]), name: parts[1])
    }

    @objc private func openHistory() { showSettings(.history) }
    @objc private func openSettings() { showSettings(.general) }
    @objc private func installUpdate() { updater.update() }
    @objc private func releaseNotes() { updater.openReleasePage() }
    @objc private func checkUpdates() { updater.check(); showSettings(.general) }
    @objc private func quitApp() { NSApp.terminate(nil) }

    // MARK: Settings window

    private var firstRunObserver: NSObjectProtocol?

    /// The first-run window waits until you're out of a full-screen app instead of pulling you out of it.
    private func showSettingsWhenNotFullScreen() {
        if !WindowList.frontIsFullScreen() { showSettings(.general); return }
        firstRunObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !WindowList.frontIsFullScreen() else { return }
                if let token = self.firstRunObserver { NSWorkspace.shared.notificationCenter.removeObserver(token) }
                self.firstRunObserver = nil
                self.showSettings(.general)
            }
        }
    }

    func showSettings(_ tab: SettingsTab) {
        settingsState.tab = tab
        if settingsWindow == nil {
            let view = SettingsView(engine: engine, store: store, updater: updater, login: login, state: settingsState,
                                    quit: { NSApp.terminate(nil) })
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Keepfront"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("KeepfrontSettings")
            // A normal window: never shown over a full-screen app, never on every Space. With the app regular
            // while it's open, macOS shows it on a desktop Space instead of floating it over a full-screen app.
            WindowRules.configureSettings(w)
            settingsWindow = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Back to a menu bar–only app once Settings closes.
        NSApp.setActivationPolicy(.accessory)
    }
}

/// The menu bar icon: two stacked windows with the front one solid. Paused shows a pause bar, off is hollow.
enum StatusIcon {
    @MainActor static func image(state: String, dot: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            // Back window
            let back = NSBezierPath(roundedRect: NSRect(x: 6.5, y: 7.5, width: 10, height: 8), xRadius: 2, yRadius: 2)
            back.lineWidth = 1.3
            back.stroke()
            // Front window
            let frontRect = NSRect(x: 1.5, y: 2.5, width: 11, height: 9)
            let front = NSBezierPath(roundedRect: frontRect, xRadius: 2.2, yRadius: 2.2)
            front.lineWidth = 1.4
            if state == "on" {
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(roundedRect: frontRect.insetBy(dx: -1.2, dy: -1.2), xRadius: 3, yRadius: 3).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                front.fill()
            } else {
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(roundedRect: frontRect.insetBy(dx: -1.2, dy: -1.2), xRadius: 3, yRadius: 3).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                front.stroke()
                if state == "paused" {
                    NSBezierPath(rect: NSRect(x: 5, y: 4.8, width: 1.6, height: 4.4)).fill()
                    NSBezierPath(rect: NSRect(x: 8.4, y: 4.8, width: 1.6, height: 4.4)).fill()
                }
            }
            if dot {
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: NSRect(x: 11, y: 10.5, width: 7.5, height: 7.5)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: NSRect(x: 12.2, y: 11.7, width: 5.2, height: 5.2)).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

#if SNAPSHOT
MainActor.assumeIsolated { _ = NSApplication.shared; Snapshot.run() }
#else
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
#endif

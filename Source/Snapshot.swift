// Snapshot builds only (./build.sh snapshot): renders the real views with demo data to PNGs, offscreen,
// for the README screenshots and the release video. Never part of a release build.

#if SNAPSHOT
import AppKit
import SwiftUI

struct DemoApp {
    let key: AppKey
    let name: String
    let symbol: String
    let colors: (UInt32, UInt32)
}

@MainActor
enum DemoIcons {
    static let apps: [DemoApp] = [
        DemoApp(key: AppKey("demo.huddle"), name: "Huddle", symbol: "video.fill", colors: (0x4FA8FF, 0x2D6CF6)),
        DemoApp(key: AppKey("demo.syncbox"), name: "Syncbox Helper", symbol: "arrow.triangle.2.circlepath", colors: (0x3DDC97, 0x14A86B)),
        DemoApp(key: AppKey("demo.pinger"), name: "Pinger", symbol: "bubble.left.and.bubble.right.fill", colors: (0xC46BFF, 0x9B3BF0)),
        DemoApp(key: AppKey("demo.updater"), name: "Updatebot", symbol: "arrow.down.circle.fill", colors: (0xFFB020, 0xF08A00)),
        DemoApp(key: AppKey("demo.printer"), name: "Print Center", symbol: "printer.fill", colors: (0x8A93A6, 0x5C6475)),
        DemoApp(key: AppKey("demo.notes"), name: "Quillpad", symbol: "pencil.line", colors: (0xFF7A59, 0xE8553A)),
        DemoApp(key: AppKey("demo.mail"), name: "Postbox", symbol: "envelope.fill", colors: (0x35C4E8, 0x1494C4)),
        DemoApp(key: AppKey("demo.music"), name: "Tunebar", symbol: "music.note", colors: (0xFF5FA2, 0xE0307D)),
    ]

    static func icon(for key: AppKey) -> NSImage? {
        guard let app = apps.first(where: { $0.key == key }) else { return nil }
        return draw(app)
    }

    static func draw(_ app: DemoApp, size: CGFloat = 64) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let tile = rect.insetBy(dx: size * 0.06, dy: size * 0.06)
            let path = NSBezierPath(roundedRect: tile, xRadius: size * 0.22, yRadius: size * 0.22)
            NSGradient(colors: [color(app.colors.0), color(app.colors.1)])!.draw(in: path, angle: -90)
            let config = NSImage.SymbolConfiguration(pointSize: size * 0.42, weight: .semibold).applying(.init(paletteColors: [.white]))
            if let glyph = NSImage(systemSymbolName: app.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let g = glyph.size
                glyph.draw(in: NSRect(x: rect.midX - g.width / 2, y: rect.midY - g.height / 2, width: g.width, height: g.height))
            }
            return true
        }
    }

    static func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

@MainActor
enum Snapshot {
    static func demoHistory(now: Date) -> [HistoryEntry] {
        // Deterministic: a fixed pattern of blocks per app per day.
        let pattern: [(Int, Int, String, Bool)] = [ // (app index, days ago, reason, blocked)
            (0, 0, "typing", true), (0, 0, "typing", true), (0, 0, "launchWait", true), (1, 0, "invisible", true),
            (1, 0, "invisible", true), (2, 0, "typing", true), (3, 0, "notYou", true), (0, 0, "typing", true),
            (5, 0, "clickedIt", false), (6, 0, "shortcut", false), (0, 1, "typing", true), (1, 1, "invisible", true),
            (1, 1, "invisible", true), (2, 1, "typing", true), (0, 2, "typing", true), (0, 2, "typing", true),
            (3, 2, "notYou", true), (1, 3, "invisible", true), (2, 3, "typing", true), (2, 3, "typing", true),
            (0, 4, "launchWait", true), (4, 4, "typing", true), (1, 5, "invisible", true), (0, 5, "typing", true),
            (0, 5, "typing", true), (2, 5, "typing", true), (3, 6, "notYou", true), (1, 6, "invisible", true),
        ]
        var out: [HistoryEntry] = []
        for (i, p) in pattern.enumerated() {
            let app = DemoIcons.apps[p.0]
            let minutes = Double((i * 37) % 300 + 5)
            let date = Calendar.current.date(byAdding: .day, value: -p.1, to: now)!.addingTimeInterval(-minutes * 60)
            out.append(HistoryEntry(date: date, app: app.key, name: app.name, from: ["Quillpad", "Postbox", "Quillpad"][i % 3],
                                    blocked: p.3, reason: p.2, level: .medium))
        }
        return out.sorted { $0.date < $1.date }
    }

    static func run() {
        NSApp.setActivationPolicy(.prohibited)
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KEEPFRONT_SNAPSHOT_DIR"] ?? "docs/snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        if let icon = NSImage(contentsOfFile: "Source/icon.png") { NSApp.applicationIconImage = icon }

        let iconDir = out.appendingPathComponent("icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: iconDir, withIntermediateDirectories: true)
        for app in DemoIcons.apps { write(DemoIcons.draw(app, size: 128), to: iconDir.appendingPathComponent("\(app.name).png")) }
        for (state, dot) in [("on", false), ("on", true), ("paused", false), ("off", false)] {
            write(StatusIcon.image(state: state, dot: dot), scale: 4, to: iconDir.appendingPathComponent("status-\(state)\(dot ? "-dot" : "").png"))
        }

        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("keepfront-snapshot-\(UUID().uuidString)")
        let store = Store(folder: tmp)
        store.settings.onboarded = true
        store.settings.autoCheckUpdates = false
        let now = Date()
        store.loadDemo(history: demoHistory(now: now), rules: [
            RuleEntry(app: DemoIcons.apps[1].key, name: "Syncbox Helper", path: nil, rule: .never),
            RuleEntry(app: DemoIcons.apps[0].key, name: "Huddle", path: nil, rule: .follow),
            RuleEntry(app: DemoIcons.apps[4].key, name: "Print Center", path: nil, rule: .allow),
        ])
        let engine = Engine(store: store)
        engine.recount()
        let updater = Updater(store: store)
        let login = LoginItem()

        // Pills
        let pills: [(String, [(AppKey, String, Int, BlockReason, Bool)])] = [
            ("pill", [(DemoIcons.apps[0].key, "Huddle", 1, .typing, false)]),
            ("pill-queue", [(DemoIcons.apps[0].key, "Huddle", 2, .typing, false), (DemoIcons.apps[2].key, "Pinger", 1, .typing, false)]),
            ("pill-flapping", [(DemoIcons.apps[1].key, "Syncbox Helper", 9, .invisible, true)]),
            ("pill-launch", [(DemoIcons.apps[3].key, "Updatebot", 1, .launchWait, false)]),
        ]
        for (name, items) in pills {
            let e = Engine(store: store)
            e.loadDemoQueue(items)
            for dark in [false, true] {
                render(PillView(engine: e, hover: { _ in }, done: {}).padding(24), width: 548, dark: dark,
                       to: out.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
            }
        }

        for tab in [SettingsTab.general, .apps, .history] {
            for dark in [false, true] {
                let state = SettingsState()
                state.tab = tab
                let view = SettingsView(engine: engine, store: store, updater: updater, login: login, state: state, quit: {})
                    .frame(height: tab == .general ? 1040 : 760)
                render(view, width: 560, dark: dark, to: out.appendingPathComponent("settings-\(tab.rawValue)\(dark ? "-dark" : "").png"))
            }
        }

        // Empty states
        let emptyStore = Store(folder: tmp.appendingPathComponent("empty"))
        let emptyEngine = Engine(store: emptyStore)
        for tab in [SettingsTab.apps, .history] {
            let state = SettingsState()
            state.tab = tab
            render(SettingsView(engine: emptyEngine, store: emptyStore, updater: updater, login: login, state: state, quit: {}).frame(height: 600),
                   width: 560, dark: false, to: out.appendingPathComponent("settings-\(tab.rawValue)-empty.png"))
        }
        try? FileManager.default.removeItem(at: tmp)
        print("snapshots in \(out.path)")
    }

    static func render<V: View>(_ view: V, width: CGFloat, dark: Bool, to url: URL) {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).environment(\.controlActiveState, .key))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: width, height: max(size.height, 1))
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        host.layoutSubtreeIfNeeded()
        let bounds = host.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = bounds.size
        host.cacheDisplay(in: bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func write(_ image: NSImage, scale: CGFloat = 1, to url: URL) {
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif

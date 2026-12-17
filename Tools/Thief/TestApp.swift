// Thief and Victim: two tiny test apps for proving Keepfront works (see Tools/README.md).
//
// Victim is a window with a text box that counts the keystrokes it receives.
// Thief steals focus on a timer, in one of several ways real apps do, and counts keystrokes that land in it.
// Both write their counts (never the characters) to $KF_LAB_DIR/<role>.json.
//
//   Thief.app --args --mode activate|legacy|front|windowless --every 3 --count 5

import AppKit

let role = Bundle.main.bundleIdentifier?.hasSuffix(".thief") == true ? "thief" : "victim"
let args = CommandLine.arguments
func arg(_ name: String, _ fallback: String) -> String {
    if let i = args.firstIndex(of: name), i + 1 < args.count { return args[i + 1] }
    return fallback
}
let mode = arg("--mode", "activate")
let every = Double(arg("--every", "3")) ?? 3
let count = Int(arg("--count", "5")) ?? 5
let labDir = ProcessInfo.processInfo.environment["KF_LAB_DIR"] ?? NSTemporaryDirectory()

final class CountingField: NSTextView {
    var keys = 0
    var onKey: () -> Void = {}
    override func keyDown(with event: NSEvent) { keys += 1; onKey(); super.keyDown(with: event) }
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    let field = CountingField()
    var steals = 0
    var stealTimes: [Double] = []

    func applicationDidFinishLaunching(_ n: Notification) {
        if !(role == "thief" && mode == "windowless") {
            let w = NSWindow(contentRect: NSRect(x: role == "thief" ? 520 : 120, y: 300, width: 380, height: 220),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = role == "thief" ? "Thief (test app)" : "Victim (test app): type here"
            let scroll = NSScrollView(frame: w.contentView!.bounds.insetBy(dx: 12, dy: 12))
            scroll.autoresizingMask = [.width, .height]
            field.frame = scroll.bounds
            field.font = .systemFont(ofSize: 15)
            field.isRichText = false
            field.backgroundColor = role == "thief" ? NSColor.systemRed.withAlphaComponent(0.15) : NSColor.textBackgroundColor
            scroll.documentView = field
            w.contentView?.addSubview(scroll)
            w.makeFirstResponder(field)
            w.makeKeyAndOrderFront(nil)
            window = w
        }
        field.onKey = { [weak self] in self?.save() }
        save()
        if role == "victim" {
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        var left = count
        Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.steal()
                left -= 1
                if left <= 0 { t.invalidate() }
            }
        }
    }

    func steal() {
        steals += 1
        stealTimes.append(ProcessInfo.processInfo.systemUptime)
        switch mode {
        case "legacy":
            NSApp.activate(ignoringOtherApps: true)        // the deprecated call many apps still use
        case "front":
            NSApp.activate(ignoringOtherApps: true)
            window?.orderFrontRegardless()
            window?.makeKey()
        case "windowless":
            NSApp.activate(ignoringOtherApps: true)        // takes focus with no window at all
        default:
            _ = NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.activate()
        }
        save()
    }

    func save() {
        let info: [String: Any] = ["role": role, "pid": ProcessInfo.processInfo.processIdentifier, "keys": field.keys,
                                   "steals": steals, "stealTimes": stealTimes, "mode": mode]
        if let data = try? JSONSerialization.data(withJSONObject: info) {
            try? data.write(to: URL(fileURLWithPath: labDir).appendingPathComponent("\(role).json"))
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}

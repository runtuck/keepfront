// Checks Keepfront's window rules off-screen: windows are configured, never shown.

import AppKit

var checks = 0, failures = 0
@MainActor func check(_ ok: Bool, _ message: String) {
    checks += 1
    if !ok { failures += 1; print("FAIL: \(message)") }
}

MainActor.assumeIsolated {
    let pill = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
    WindowRules.configurePill(pill)
    let settings = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
    WindowRules.configureSettings(settings)

    for (name, w) in [("pill", pill as NSWindow), ("settings", settings)] {
        check(w.collectionBehavior.isDisjoint(with: WindowRules.forbidden), "\(name) never joins a full-screen Space")
        check(w.collectionBehavior.contains(.fullScreenNone), "\(name) never goes full screen itself")
        check(!w.isVisible, "\(name) is not shown by configuring it")
    }
    check(settings.level == .normal, "settings is a normal-level window")
    check(settings.collectionBehavior.contains(.managed), "settings is managed by Spaces like any window")
    check(pill.collectionBehavior.contains(.ignoresCycle), "pill stays out of window cycling")
    check(pill.level.rawValue < NSWindow.Level.screenSaver.rawValue, "pill stays below screen-saver level")
}

print("\(checks - failures)/\(checks) window checks passed")
exit(failures == 0 ? 0 : 1)

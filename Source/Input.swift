// What Keepfront knows about your input: only *when* you last typed, clicked or held a modifier, never which keys.
// Everything here works without Accessibility, Input Monitoring or Screen Recording:
//  - CGEventSource timing (seconds since the last key down, mouse down, gesture) and the current modifier flags;
//  - a global mouse-down monitor, to see which window a click landed on (mouse monitors need no permission);
//  - the on-screen window list without titles (owner, layer, bounds), which needs no Screen Recording.

import AppKit
import CoreGraphics

@MainActor
final class InputMonitor {
    private let state = CGEventSourceStateID.combinedSessionState
    private var mouseMonitor: Any?
    private var timer: Timer?
    private var fastUntil: Double = 0
    private var fast = false

    /// Last time ⌘, ⌃ or ⌥ was seen held (monotonic seconds).
    private(set) var lastModifier: Double?
    /// Last time a launcher's panel was on screen (sampled while you type).
    private(set) var lastLauncher: Double?
    /// Apps seen with a panel of their own on screen while you typed (quick-entry boxes and the like), and when.
    private(set) var lastPanel: [Int32: Double] = [:]
    /// Last Space change (swipe, Mission Control, switching to a full-screen app).
    var lastSpaceChange: Double?
    private var tickCount = 0
    /// The last click: when, and whose window it landed on.
    private(set) var lastClick: (time: Double, pid: Int32, layer: Int)?

    var ownPID: Int32 { ProcessInfo.processInfo.processIdentifier }

    static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    func start() {
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteClick() }
        }
        // A slow heartbeat. While you use the keyboard it samples the modifier keys quickly, so ⌘-Tab and other
        // shortcuts can be told apart from typing; when the keyboard is idle it does almost nothing.
        schedule(fast: false)
    }

    func stop() {
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        mouseMonitor = nil
        timer?.invalidate()
        timer = nil
    }

    private func schedule(fast: Bool) {
        timer?.invalidate()
        self.fast = fast
        let t = Timer(timeInterval: fast ? 0.04 : 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = fast ? 0.01 : 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = InputMonitor.now()
        let keyAge = min(secondsSince(.keyDown), secondsSince(.flagsChanged))
        if keyAge < 2.5 { fastUntil = now + 3 }
        sampleModifiers(now)
        // While typing, look for a launcher panel about 8 times a second: Spotlight, Raycast and Alfred
        // are panels that never become the front app, so this is how Keepfront knows you used one.
        tickCount &+= 1
        if fast && tickCount % 3 == 0 { sampleLaunchers(now) }
        let wantFast = now < fastUntil
        if wantFast != fast { schedule(fast: wantFast) }
    }

    @discardableResult
    func sampleModifiers(_ now: Double = InputMonitor.now()) -> Bool {
        let flags = CGEventSource.flagsState(state)
        let held = flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate)
        if held { lastModifier = now }
        return held
    }

    private func sampleLaunchers(_ now: Double) {
        let windows = WindowList.windows()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        // Any app other than the one in front with a floating panel up while you type: you may be typing into it
        // (a launcher, a quick-entry box), so it coming forward next is your doing.
        for w in windows where w.layer > 0 && w.pid != ownPID && w.pid != front && WindowMath.isVisible(w) {
            lastPanel[w.pid] = now
        }
        lastPanel = lastPanel.filter { now - $0.value < 10 }
        let pids = Set(NSWorkspace.shared.runningApplications.filter { BuiltIn.isLauncher(Engine.key(of: $0)) }.map(\.processIdentifier))
        guard !pids.isEmpty else { return }
        if windows.contains(where: { pids.contains($0.pid) && $0.layer > 0 && WindowMath.isVisible($0) }) { lastLauncher = now }
    }

    func lastPanel(of pid: Int32) -> Double? { lastPanel[pid] }

    var lastFlagsChange: Double? {
        let s = secondsSince(.flagsChanged)
        return s.isFinite && s < 86_400 ? InputMonitor.now() - s : nil
    }

    private func secondsSince(_ type: CGEventType) -> Double {
        CGEventSource.secondsSinceLastEventType(state, eventType: type)
    }

    private func noteClick() {
        let now = InputMonitor.now()
        let p = NSEvent.mouseLocation
        // Convert from AppKit's bottom-left screen coordinates to Core Graphics' top-left ones.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let owner = WindowList.owner(at: p.x, primaryHeight - p.y)
        lastClick = (now, owner?.pid ?? 0, owner?.layer ?? 0)
    }

    // MARK: Snapshot for the policy

    var lastKey: Double? {
        let s = secondsSince(.keyDown)
        return s.isFinite && s < 86_400 ? InputMonitor.now() - s : nil
    }

    /// The last mouse button down or trackpad swipe (Mission Control, Spaces and the like).
    var lastPointer: Double? {
        var s = min(secondsSince(.leftMouseDown), secondsSince(.rightMouseDown), secondsSince(.otherMouseDown))
        for raw: UInt32 in [31] { // swipe
            if let t = CGEventType(rawValue: raw) { s = min(s, secondsSince(t)) }
        }
        return s.isFinite && s < 86_400 ? InputMonitor.now() - s : nil
    }

    /// The last scroll, pinch or swipe: not a click, but proof that your hands left the keyboard. (Only these
    /// types: other raw event numbers are also stamped by key presses, which would hide real typing.)
    var lastScroll: Double? {
        var s = secondsSince(.scrollWheel)
        for raw: UInt32 in [30, 31] { // magnify, swipe
            if let t = CGEventType(rawValue: raw) { s = min(s, secondsSince(t)) }
        }
        return s.isFinite && s < 86_400 ? InputMonitor.now() - s : nil
    }

    /// Where the last click landed, relative to the app coming forward.
    func clickTarget(for pid: Int32, pointer: Double?) -> ClickTarget {
        guard let pointer else { return .none }
        if lastClick.map({ abs($0.time - pointer) < 0.75 }) != true {
            // The click may not have reached the monitor yet: read the window under the pointer now.
            guard InputMonitor.now() - pointer < 0.6 else { return .none }
            noteClick()
        }
        guard let click = lastClick else { return .none }
        if click.pid == pid { return .thisApp }
        if click.pid == ownPID { return .keepfront }
        if let owner = NSRunningApplication(processIdentifier: click.pid)?.bundleIdentifier {
            if owner == "com.apple.dock" { return .dock }
            if BuiltIn.system.contains(owner) { return .systemUI }
        }
        // The menu bar and its status items belong to many owners; their layers give them away.
        if click.layer == 24 || click.layer == 25 || click.layer == 101 { return .systemUI }
        return click.pid == 0 ? .none : .otherApp
    }
}

enum WindowList {
    /// On-screen windows, front to back, without titles (so no Screen Recording permission is involved).
    static func windows() -> [WindowFacts] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let b = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1
            let onScreen = info[kCGWindowIsOnscreen as String] as? Bool ?? true
            return WindowFacts(pid: pid, layer: layer, alpha: alpha,
                               bounds: CGRectCodable(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height),
                               onScreen: onScreen)
        }
    }

    static func hasVisibleWindow(pid: Int32) -> Bool { WindowMath.hasVisibleWindow(pid: pid, in: windows()) }

    static func owner(at x: Double, _ y: Double) -> (pid: Int32, layer: Int)? { WindowMath.owner(at: x, y, in: windows()) }

    /// True while the app in front is full screen (or a borderless window fills its display), so nothing of
    /// Keepfront's should appear over it.
    static func frontIsFullScreen() -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return false }
        let displays = ids.prefix(Int(count)).map { id -> CGRectCodable in
            let r = CGDisplayBounds(id)
            return CGRectCodable(x: r.minX, y: r.minY, width: r.width, height: r.height)
        }
        return WindowMath.coversDisplay(pid: pid, in: windows(), displays: displays)
    }
}

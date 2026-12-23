// Unit tests for Source/Logic.swift. Run with ./build.sh test.

import CryptoKit
import Foundation

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("FAIL line \(line): \(message)")
    }
}

let thief = AppKey("com.example.thief")
let editor = AppKey("com.example.editor")
let browser = AppKey("com.example.browser")

/// An activation of `thief` over `editor` at t = 100, with no recent input unless given.
func act(_ edit: (inout Activation) -> Void = { _ in }) -> Activation {
    var a = Activation(app: thief, previous: editor, now: 100)
    a.lastKey = 40
    a.lastPointer = 30
    a.hasVisibleWindow = true
    a.appInSystemLocation = true
    edit(&a)
    return a
}

func policy(_ level: Level, rules: [AppKey: Rule] = [:], typing: Double = 1.5) -> Policy {
    var p = Policy()
    p.level = level
    p.rules = rules
    p.typingWindow = typing
    return p
}

let low = policy(.low), medium = policy(.medium), high = policy(.high), off = policy(.off)

// MARK: Typing window

check(low.decide(act { $0.lastKey = 99.5 }) == .block(.typing), "typing 0.5 s ago blocks at Low")
check(medium.decide(act { $0.lastKey = 99.5 }) == .block(.typing), "typing blocks at Medium")
check(high.decide(act { $0.lastKey = 99.5 }) == .block(.typing), "typing blocks at High")
check(off.decide(act { $0.lastKey = 99.5 }) == .allow(.off), "Off allows everything")
check(low.decide(act { $0.lastKey = 98.4 }) == .allow(.notTyping), "a key 1.6 s ago is outside the default 1.5 s window")
check(low.decide(act { $0.lastKey = 98.6 }) == .block(.typing), "a key 1.4 s ago is inside the window")
check(policy(.low, typing: 3).decide(act { $0.lastKey = 97.5 }) == .block(.typing), "typing window is configurable (3 s)")
check(policy(.low, typing: 0.5).decide(act { $0.lastKey = 99.4 }) == .allow(.notTyping), "0.5 s window lets a 0.6 s old key through")
check(low.decide(act { $0.lastKey = 100.5 }) == .allow(.notTyping), "a key timestamp in the future is ignored")
check(low.decide(act { $0.lastKey = nil }) == .allow(.notTyping), "no keystroke ever: not typing")

var paused = low; paused.paused = true
check(paused.decide(act { $0.lastKey = 99.9 }) == .allow(.paused), "paused allows")

// MARK: Clicks

check(high.decide(act { $0.lastPointer = 99.8; $0.clickTarget = .thisApp }) == .allow(.clickedIt), "clicking the app lets it in, even at High")
check(high.decide(act { $0.lastPointer = 99.8; $0.clickTarget = .dock }) == .allow(.clickedIt), "a Dock click lets it in")
check(high.decide(act { $0.lastPointer = 99.0; $0.clickTarget = .otherApp }) == .allow(.click), "a link you just clicked lets its app in")
check(high.decide(act { $0.lastPointer = 99.8; $0.clickTarget = .systemUI }) == .allow(.clickedIt), "a notification or menu bar click lets it in")
check(high.decide(act { $0.lastPointer = 97.5; $0.clickTarget = .otherApp }) == .block(.notYou), "a click 2.5 s ago no longer explains it")
check(low.decide(act { $0.lastPointer = 99.0; $0.lastKey = 99.5; $0.clickTarget = .otherApp }) == .block(.typing),
      "typing after a click means you moved on: blocked")
check(low.decide(act { $0.lastPointer = 99.6; $0.lastKey = 99.5; $0.clickTarget = .thisApp }) == .allow(.clickedIt),
      "a click after your last keystroke wins over typing")
check(high.decide(act { $0.lastPointer = 99.8; $0.clickTarget = .keepfront }) == .block(.notYou),
      "a click on Keepfront's own pill doesn't explain another app")
check(high.decide(act { $0.lastPointer = 99.8; $0.clickTarget = .none }) == .allow(.click), "a gesture (no click target) counts as you")

// MARK: ⌘-Tab and shortcuts

check(low.decide(act { $0.lastKey = 99.9; $0.lastModifier = 99.95 }) == .allow(.shortcut), "⌘-Tab (modifier just released) allowed while typing")
check(high.decide(act { $0.modifierHeldNow = true }) == .allow(.shortcut), "a held modifier means a shortcut")
check(low.decide(act { $0.lastKey = 99.9; $0.lastModifier = 99.0 }) == .block(.typing), "a modifier 1 s ago doesn't excuse typing")

// MARK: Launchers, Go, system

check(high.decide(act { $0.previous = AppKey("com.raycast.macos") }) == .allow(.launcher), "opened from Raycast")
check(high.decide(act { $0.previous = AppKey("com.apple.Spotlight"); $0.lastKey = 99.9 }) == .allow(.launcher), "opened from Spotlight while typing")
check(high.decide(act { $0.app = AppKey("com.raycast.macos"); $0.lastKey = 99.9 }) == .allow(.ruleAllow), "launchers themselves are always allowed")
check(high.decide(act { $0.lastGo = 99; $0.lastKey = 99.9 }) == .allow(.go), "Go (shortcut or pill) lets the app in")
check(high.decide(act { $0.lastGo = 96; $0.lastKey = 99.9 }) == .block(.typing), "a Go 4 s ago has expired")
check(high.decide(act { $0.app = AppKey("com.apple.SecurityAgent"); $0.lastKey = 99.9 }) == .allow(.system), "password prompts always come through")
check(high.decide(act { $0.app = AppKey("com.apple.coreautha"); $0.lastKey = 99.9 }) == .allow(.system), "Touch ID prompt comes through")
check(high.decide(act { $0.app = AppKey("com.apple.loginwindow") }) == .allow(.system), "login window comes through")
check(high.decide(act { $0.app = AppKey(BuiltIn.keepfront); $0.lastKey = 99.9 }) == .allow(.keepfront), "Keepfront itself")
check(high.decide(act { $0.previous = thief }) == .allow(.sameApp), "same app")
check(high.decide(act { $0.previous = nil }) == .allow(.sameApp), "no previous app")
check(high.decide(act { $0.previousGone = true; $0.lastKey = 99.9 }) == .allow(.previousGone), "previous app quit or hid")

check(high.decide(act { $0.app = AppKey("com.apple.SecurityAgent"); $0.appInSystemLocation = false; $0.lastKey = 99.9 }) == .block(.typing),
      "a system bundle id outside /System isn't trusted")

// ⌘-Tab from an idle keyboard: the poller may miss ⌘, but the release (flags change) is newer than the Tab.
check(low.decide(act { $0.lastKey = 99.8; $0.lastFlagsChange = 99.9 }) == .allow(.shortcut), "modifier release after the last key = shortcut")
check(low.decide(act { $0.lastKey = 99.9; $0.lastFlagsChange = 99.8 }) == .block(.typing), "a modifier change before the last key is typing")
check(low.decide(act { $0.lastKey = 99.0; $0.lastFlagsChange = 98.5 }) == .block(.typing), "an old modifier change doesn't count")

// Launchers use panels that never become the front app: a panel seen just now counts.
check(high.decide(act { $0.lastKey = 99.9; $0.lastLauncher = 99.7 }) == .allow(.launcher), "launcher panel seen just now")
check(high.decide(act { $0.lastKey = 99.9; $0.lastLauncher = 97 }) == .block(.typing), "launcher panel 3 s ago doesn't count")

// High: a click elsewhere only explains an app within 1 s.
check(high.decide(act { $0.lastPointer = 98.5; $0.clickTarget = .otherApp }) == .block(.notYou), "High: click elsewhere 1.5 s ago doesn't count")
check(medium.decide(act { $0.lastPointer = 98.5; $0.clickTarget = .otherApp }) == .allow(.click), "Medium: click elsewhere 1.5 s ago counts")

// Started from the keyboard: launched after your last key, nothing typed since.
check(low.decide(act { $0.lastKey = 99.5; $0.launch = LaunchFacts(at: 99.6, userTriggered: true, inputSince: false) }) == .allow(.launchedByYou),
      "Return in Terminal on `open -a`: the launched app comes forward")
check(low.decide(act { $0.lastKey = 99.8; $0.launch = LaunchFacts(at: 99.6, userTriggered: true, inputSince: true) }) == .block(.typing),
      "typed after it launched: still typing")

// MARK: Rules

check(policy(.high, rules: [thief: .allow]).decide(act { $0.lastKey = 99.9 }) == .allow(.ruleAllow), "Always allow beats typing")
check(policy(.low, rules: [thief: .never]).decide(act()) == .block(.never), "Never blocks even when idle at Low")
check(policy(.low, rules: [thief: .never]).decide(act { $0.lastPointer = 99.5; $0.clickTarget = .otherApp }) == .block(.never),
      "Never ignores clicks elsewhere")
check(policy(.low, rules: [thief: .never]).decide(act { $0.lastPointer = 99.5; $0.clickTarget = .thisApp }) == .allow(.clickedIt),
      "Never allows a click on the app itself")
check(policy(.low, rules: [thief: .never]).decide(act { $0.lastModifier = 99.9 }) == .allow(.shortcut), "Never allows ⌘-Tab")
check(policy(.low, rules: [thief: .never]).decide(act { $0.lastGo = 99.9 }) == .allow(.go), "Never allows the Go shortcut")
check(policy(.off, rules: [thief: .never]).decide(act()) == .allow(.off), "Off overrides Never")
check(policy(.low, rules: [thief: .follow]).decide(act()) == .allow(.notTyping), "Follow level")
check(policy(.low, rules: [AppKey("com.raycast.macos"): .never]).rule(for: AppKey("com.raycast.macos")) == .allow, "launchers can't be set to Never")

// MARK: Launch rule

let launchedThenTyped = LaunchFacts(at: 90, userTriggered: true, inputSince: true)
let launchedUntouched = LaunchFacts(at: 95, userTriggered: true, inputSince: false)
let backgroundLaunch = LaunchFacts(at: 95, userTriggered: false, inputSince: false)
check(medium.decide(act { $0.launch = launchedThenTyped; $0.lastKey = 97 }) == .block(.launchWait),
      "Medium: launched, then you moved on: it waits")
check(low.decide(act { $0.launch = launchedThenTyped; $0.lastKey = 97 }) == .allow(.notTyping), "Low has no launch rule")
check(medium.decide(act { $0.launch = launchedUntouched }) == .allow(.launchedByYou), "Medium: launched and you waited: it comes forward")
check(high.decide(act { $0.launch = launchedUntouched }) == .allow(.launchedByYou), "High: an app you launched and waited for comes forward")
check(high.decide(act { $0.launch = backgroundLaunch }) == .block(.notYou), "High: a background launch doesn't come forward")
check(medium.decide(act { $0.launch = backgroundLaunch }) == .allow(.notTyping), "Medium: a background launch while idle is fine")
check(medium.decide(act { $0.launch = launchedUntouched; $0.lastKey = 99.8 }) == .block(.typing), "typing still wins over the launch")

// MARK: Invisible-window guard

check(low.decide(act { $0.hasVisibleWindow = false; $0.lastKey = 99.6 }) == .block(.invisible), "no visible window while you type is a steal")
check(medium.decide(act { $0.hasVisibleWindow = false }) == .allow(.notTyping), "fail open: a windowless app while you're idle is let be")
check(high.decide(act { $0.hasVisibleWindow = false }) == .block(.invisible), "High: a windowless grab is still held back")

// MARK: Switching back and forth without typing (1.0.1: these must never block)

do {
    // Tucker's case: typing in one app, then moving to another a moment later by hand.
    let typedJustNow = 99.4
    // ⌘-Tab: the Tab key counts as a key down, but ⌘'s release comes after it.
    check(medium.decide(act { $0.lastKey = 99.7; $0.lastFlagsChange = 99.9 }) == .allow(.shortcut), "⌘-Tab right after typing")
    check(medium.decide(act { $0.lastKey = 98.9; $0.lastFlagsChange = 99.0 }) == .allow(.notTyping),
          "a modifier press after the last key means you'd stopped typing, even past the shortcut window")
    // Dock click and clicking a window.
    check(medium.decide(act { $0.lastKey = typedJustNow; $0.lastPointer = 99.8; $0.clickTarget = .dock }) == .allow(.clickedIt), "Dock click")
    check(medium.decide(act { $0.lastKey = typedJustNow; $0.lastPointer = 99.8; $0.clickTarget = .thisApp }) == .allow(.clickedIt), "click on its window")
    // Spotlight / Raycast / Alfred and any app's own quick-entry panel.
    check(medium.decide(act { $0.lastKey = 99.9; $0.lastLauncher = 99.8 }) == .allow(.launcher), "picked in Spotlight")
    check(medium.decide(act { $0.lastKey = 99.9; $0.lastOwnPanel = 99.7 }) == .allow(.launcher),
          "typed into the app's own quick-entry panel, then its window came forward")
    check(medium.decide(act { $0.lastKey = 99.9; $0.lastOwnPanel = 97.0 }) == .block(.typing), "an old panel doesn't excuse a steal")
    // Trackpad: swiping between desktops or full-screen apps, Mission Control.
    check(medium.decide(act { $0.lastKey = typedJustNow; $0.lastSpaceChange = 99.7 }) == .allow(.spaceSwitch), "swipe to a full-screen app")
    check(medium.decide(act { $0.lastKey = typedJustNow; $0.lastSpaceChange = 100.3 }) == .allow(.spaceSwitch),
          "the Space change can be reported just after the app")
    check(high.decide(act { $0.lastKey = typedJustNow; $0.lastSpaceChange = 99.8 }) == .allow(.spaceSwitch), "High: swipes are yours too")
    check(medium.decide(act { $0.lastKey = typedJustNow; $0.lastScroll = 99.6 }) == .allow(.notTyping), "scrolled after typing: not typing")
    check(medium.decide(act { $0.lastKey = typedJustNow; $0.lastScroll = 99.6; $0.hasVisibleWindow = false }) == .allow(.notTyping),
          "a swipe whose app is still on its way from another Space isn't held back")
    // Back and forth, idle: nothing at all.
    for level in [Level.low, .medium] {
        check(policy(level).decide(act { _ in }) == .allow(.notTyping), "\(level): idle switch allowed")
    }
    // The real steal is still caught: typing, nothing else since.
    check(medium.decide(act { $0.lastKey = 99.8; $0.lastFlagsChange = 90; $0.lastScroll = 80; $0.lastSpaceChange = 50 }) == .block(.typing),
          "an app jumping in mid-word is still bounced")
}
check(low.decide(act { $0.hasVisibleWindow = nil }) == .allow(.notTyping), "unknown windows aren't held against an app")
check(low.decide(act { $0.hasVisibleWindow = false; $0.lastPointer = 99.5; $0.clickTarget = .dock }) == .allow(.clickedIt),
      "a windowless app you clicked in the Dock is fine")
check(low.decide(act { $0.hasVisibleWindow = false; $0.modifierHeldNow = true }) == .allow(.shortcut), "⌘-Tab to a windowless app is fine")
check(off.decide(act { $0.hasVisibleWindow = false }) == .allow(.off), "Off ignores the invisible guard")

// MARK: Levels order

check(Level.off < .low && Level.low < .medium && Level.medium < .high, "levels are ordered")

// MARK: Flapping

do {
    var f = FlapGuard(limit: 5, window: 60)
    for i in 0..<5 { f.record(thief, at: Double(i)) }
    check(!f.isFlapping(thief, at: 5), "5 tries in a minute is not flapping")
    check(f.record(thief, at: 6) == 6, "sixth try counted")
    check(f.isFlapping(thief, at: 6), "6 tries in a minute is flapping")
    check(!f.isFlapping(thief, at: 70), "old tries fall out of the window")
    check(!f.isFlapping(editor, at: 6), "flapping is per app")
    f.forget(thief)
    check(f.count(thief, at: 6) == 0, "forget clears")
    for i in 0..<500 { f.record(browser, at: 10 + Double(i) * 0.01) }
    check(f.events[browser]!.count <= 200, "history per app is bounded")
}

do {
    var r = RestoreLimiter(burst: 3, per: 2)
    check(r.allow(at: 0) && r.allow(at: 0.1) && r.allow(at: 0.2), "three restores allowed")
    check(!r.allow(at: 0.3), "fourth within 2 s refused")
    check(r.allow(at: 2.1), "allowed again after the window")
}

// MARK: Attention queue

do {
    var q = AttentionQueue()
    let d = Date(timeIntervalSince1970: 1000)
    q.add(key: thief, name: "Thief", pid: 10, reason: .typing, at: d, flapping: false)
    q.add(key: browser, name: "Browser", pid: 11, reason: .notYou, at: d, flapping: false)
    q.add(key: thief, name: "Thief", pid: 10, reason: .typing, at: d.addingTimeInterval(1), flapping: true)
    check(q.items.count == 2, "one entry per app")
    check(q.first?.key == thief && q.first?.tries == 2 && q.first?.flapping == true, "repeat moves to front, counts tries, keeps flapping")
    q.keep(runningPIDs: [11])
    check(q.items.map(\.key) == [browser], "apps that quit are dropped")
    for i in 0..<30 { q.add(key: AppKey("a.\(i)"), name: "A", pid: Int32(i), reason: .typing, at: d, flapping: false) }
    check(q.items.count == AttentionQueue.maxItems, "queue is bounded")
    q.removeAll()
    check(q.isEmpty, "remove all")
}

// MARK: History

do {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Denver")!
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9))!
    func e(_ app: AppKey, _ name: String, hoursAgo: Double, blocked: Bool = true) -> HistoryEntry {
        HistoryEntry(date: now.addingTimeInterval(-hoursAgo * 3600), app: app, name: name, from: "Editor", blocked: blocked,
                     reason: blocked ? "typing" : "clickedIt", level: .medium)
    }
    let list = [e(thief, "Thief", hoursAgo: 1), e(thief, "Thief", hoursAgo: 2), e(browser, "Browser", hoursAgo: 3),
                e(browser, "Browser", hoursAgo: 30), e(browser, "Browser", hoursAgo: 40), e(editor, "Editor", hoursAgo: 0.5, blocked: false),
                e(thief, "Thief", hoursAgo: 24 * 40)]
    let today = HistoryMath.startOfToday(now, calendar: cal)
    check(HistoryMath.blockedCount(list, since: today) == 3, "blocked today")
    check(HistoryMath.blockedCount(list, since: HistoryMath.startOfWeek(now, calendar: cal)) == 5, "blocked in 7 days")
    let top = HistoryMath.topOffenders(list, since: HistoryMath.startOfWeek(now, calendar: cal))
    check(top.map(\.name) == ["Browser", "Thief"] && top.map(\.count) == [3, 2], "top offenders sorted by count")
    let pruned = HistoryMath.pruned(list, now: now, calendar: cal)
    check(pruned.count == 6, "30-day retention drops the 40-day-old entry")
    let days = HistoryMath.dailyBlocks(list, now: now, calendar: cal)
    check(days.count == 7 && days.last!.1 == 3, "daily blocks end with today")

    let csv = HistoryMath.csv([HistoryEntry(date: now, app: thief, name: "=HYPERLINK(\"x\")", from: "A, B", blocked: true, reason: "typing", level: .high)])
    check(csv.hasPrefix("time,app,app_id,from,result,reason,level\r\n"), "CSV header")
    check(csv.contains("\"'=HYPERLINK(\"\"x\"\")\""), "formula cell defused and quoted")
    check(csv.contains("\"A, B\""), "comma field quoted")
    check(csv.contains(",blocked,You were typing,High\r\n"), "result, reason label, level")
    check(HistoryMath.csvField("-1") == "'-1" && HistoryMath.csvField("plain") == "plain", "csv field rules")
    check(HistoryMath.csvField("\r\n=1+1") == "\"'\r\n=1+1\"", "CRLF-led formula defused and quoted")
    check(HistoryMath.csvField("a\r\n=1+1").hasPrefix("\""), "embedded CRLF quoted")
    check(HistoryMath.csvField("a;=1+1") == "\"a;=1+1\"", "semicolon quoted for semicolon locales")
    check(AppName.clean("Soft\u{202E}ware\r\nUpdate") == "Soft ware Update", "bidi and line breaks removed from names")
    check(AppName.clean(String(repeating: "x", count: 500)).count == 64, "names capped")
    check(AppName.clean("  ") == "An app" && AppName.clean(nil) == "An app", "empty names")

    // Round trip and lossy decoding
    let data = try! HistoryFile.encode(list)
    check(HistoryFile.decode(data).count == list.count, "history round trip")
    let mixed = Data("[{\"bad\":1},".utf8) + data.dropFirst()
    check(HistoryFile.decode(mixed).count == list.count, "a bad history entry is skipped, not fatal")
    check(HistoryFile.decode(Data("nope".utf8)).isEmpty, "garbage history is empty")
}

// MARK: Pause

do {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Denver")!
    let at = { (h: Int, m: Int) in cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: h, minute: m))! }
    check(PauseChoice.fifteen.until(from: at(10, 0), calendar: cal) == at(10, 15), "15 minutes")
    check(PauseChoice.hour.until(from: at(10, 0), calendar: cal) == at(11, 0), "1 hour")
    let evening = PauseChoice.tomorrow.until(from: at(22, 0), calendar: cal)
    check(evening == cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 6))!, "evening: tomorrow 6 AM")
    let lateNight = PauseChoice.tomorrow.until(from: at(1, 0), calendar: cal)
    check(lateNight == at(6, 0), "1 AM: this morning's 6 AM")
    let early = PauseChoice.tomorrow.until(from: at(5, 30), calendar: cal)
    check(early == cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 6))!, "5:30 AM: at least an hour, so the next day")
}

// MARK: Settings and rules files

do {
    let s = try! JSONDecoder().decode(SettingsData.self, from: Data("{\"level\":\"high\",\"typingWindow\":99,\"flapLimit\":1,\"silent\":\"yes\"}".utf8))
    check(s.level == .high, "level read")
    check(s.typingWindow == 5, "typing window clamped to 5")
    check(s.flapLimit == 2, "flap limit clamped")
    check(s.silent == false, "a bad field falls back to its default")
    let unknown = try! JSONDecoder().decode(SettingsData.self, from: Data("{\"level\":\"extreme\"}".utf8))
    check(unknown.level == .medium, "unknown level falls back to Medium")
    let rules = RulesFile.decode(Data("""
    [{"app":{"raw":"a.b"},"name":"A","rule":"never"},{"app":{"raw":"a.b"},"name":"Dup","rule":"allow"},
     {"app":{"raw":"c.d"},"name":"C","rule":"bogus"},{"app":{"raw":""},"name":"E","rule":"allow"}]
    """.utf8))
    check(rules.count == 1 && rules[0].rule == .never, "rules: duplicates, bad rules and empty ids dropped")
    check(AppKey(bundleID: nil, path: "relative/x") == nil && AppKey(bundleID: "", path: "/A.app")?.raw == "/A.app", "app keys")
}

// MARK: Windows

do {
    let w = { (pid: Int32, layer: Int, alpha: Double, x: Double, y: Double, wd: Double, h: Double) in
        WindowFacts(pid: pid, layer: layer, alpha: alpha, bounds: CGRectCodable(x: x, y: y, width: wd, height: h), onScreen: true)
    }
    let list = [w(5, 25, 1, 1000, 0, 22, 22), w(7, 0, 1, 100, 100, 800, 600), w(5, 0, 0, 0, 0, 500, 500), w(9, 0, 1, 0, 0, 2000, 1200)]
    check(!WindowMath.hasVisibleWindow(pid: 5, in: list), "status item and transparent windows aren't visible windows")
    check(WindowMath.hasVisibleWindow(pid: 7, in: list), "a normal window is visible")
    check(WindowMath.owner(at: 200, 200, in: list)?.pid == 7, "front-most window under the point")
    check(WindowMath.owner(at: 1005, 5, in: list)?.pid == 5, "status item owner")
    check(WindowMath.owner(at: 1900, 1100, in: list)?.pid == 9, "falls through to the window behind")
    do {
        let displays = [CGRectCodable(x: 0, y: 0, width: 1512, height: 982), CGRectCodable(x: 1512, y: 0, width: 2560, height: 1440)]
        let full = WindowFacts(pid: 30, layer: 0, alpha: 1, bounds: CGRectCodable(x: 1512, y: 0, width: 2560, height: 1440), onScreen: true)
        let zoomed = WindowFacts(pid: 31, layer: 0, alpha: 1, bounds: CGRectCodable(x: 0, y: 33, width: 1512, height: 949), onScreen: true)
        let menuBar = WindowFacts(pid: 32, layer: 24, alpha: 1, bounds: CGRectCodable(x: 0, y: 0, width: 1512, height: 982), onScreen: true)
        let ws = [full, zoomed, menuBar]
        check(WindowMath.coversDisplay(pid: 30, in: ws, displays: displays), "a window filling a display is full screen")
        check(!WindowMath.coversDisplay(pid: 31, in: ws, displays: displays), "a zoomed window below the menu bar isn't full screen")
        check(!WindowMath.coversDisplay(pid: 32, in: ws, displays: displays), "a system overlay layer doesn't count")
        check(!WindowMath.coversDisplay(pid: 33, in: ws, displays: displays), "an app with no windows isn't full screen")
    }
    check(WindowMath.owner(at: 5000, 5000, in: list) == nil, "nothing there")
    let overlay = [w(3, 0, 0.02, 0, 0, 3000, 3000)] + list
    check(WindowMath.owner(at: 200, 200, in: overlay)?.pid == 7, "a near-transparent overlay doesn't steal the click")
    var many: [HistoryEntry] = []
    let base = Date()
    for i in 0..<(HistoryMath.maxEntries + 10) {
        many.append(HistoryEntry(date: base.addingTimeInterval(Double(i) - 30000), app: thief, name: "T", from: nil, blocked: i < 5, reason: "typing", level: .low))
    }
    let prunedMany = HistoryMath.pruned(many, now: base)
    check(prunedMany.count == HistoryMath.maxEntries && prunedMany.filter(\.blocked).count == 5, "over the cap, allowed switches go first")
}

// MARK: Versions and releases

check(Version("1.2.3")! > Version("1.2.2")!, "version compare")
check(Version("v1.0.0")?.description == "1.0.0", "v prefix")
check(Version("1.0") == nil && Version("1.0.0-beta") == nil && Version("1.x.0") == nil, "bad versions rejected")

func release(tag: String, names: [String], prefix: String = "https://github.com/runtuck/keepfront/releases/download/") -> Data {
    let assets = names.map { ["name": $0, "browser_download_url": prefix + tag + "/" + $0] }
    return try! JSONSerialization.data(withJSONObject: ["tag_name": tag, "html_url": "https://github.com/runtuck/keepfront/releases/tag/" + tag,
                                                        "draft": false, "prerelease": false, "assets": assets])
}

let names = ["Keepfront-1.1.0.zip", "Keepfront-1.1.0.zip.sha256", "Keepfront-1.1.0.zip.sig"]
check(ReleaseCheck.parse(release(tag: "v1.1.0", names: names))?.version == Version("1.1.0"), "release parsed")
check(ReleaseCheck.parse(release(tag: "v1.1.0", names: Array(names.prefix(2)))) == nil, "missing signature rejected")
check(ReleaseCheck.parse(release(tag: "v1.1.0", names: names, prefix: "https://evil.example/")) == nil, "foreign download host rejected")
check(ReleaseCheck.parse(release(tag: "1.1.0", names: names)) == nil, "tag without v rejected")
check(ReleaseCheck.isAllowedRedirect(URL(string: "https://release-assets.githubusercontent.com/x")), "GitHub asset host allowed")
check(!ReleaseCheck.isAllowedRedirect(URL(string: "http://github.com/x")), "plain http refused")
check(!ReleaseCheck.isAllowedRedirect(URL(string: "https://github.com.evil.example/x")), "look-alike host refused")
let hash = String(repeating: "ab", count: 32)
check(ReleaseCheck.checksum(from: "\(hash)  Keepfront-1.1.0.zip\n", fileName: "Keepfront-1.1.0.zip") == hash, "checksum read")
check(ReleaseCheck.checksum(from: "\(hash)  Other.zip\n", fileName: "Keepfront-1.1.0.zip") == nil, "checksum for another file ignored")
check(ReleaseCheck.isDue(lastCheck: nil, now: Date()), "first check due")
check(!ReleaseCheck.isDue(lastCheck: Date(), now: Date().addingTimeInterval(60)), "not due a minute later")
check(ReleaseCheck.isDue(lastCheck: Date().addingTimeInterval(3600), now: Date()), "a check in the future is due")

do {
    let key = Curve25519.Signing.PrivateKey()
    let pub = key.publicKey.rawRepresentation.base64EncodedString()
    let sig = try! key.signature(for: ReleaseCheck.signedMessage(fileName: "Keepfront-1.1.0.zip", sha256: hash)).base64EncodedString()
    check(ReleaseCheck.verifySignature(sig, fileName: "Keepfront-1.1.0.zip", sha256: hash, publicKey: pub), "signature verifies")
    check(!ReleaseCheck.verifySignature(sig, fileName: "Keepfront-1.2.0.zip", sha256: hash, publicKey: pub), "signature bound to file name")
    check(!ReleaseCheck.verifySignature(sig, fileName: "Keepfront-1.1.0.zip", sha256: String(repeating: "cd", count: 32), publicKey: pub), "signature bound to hash")
    check(!ReleaseCheck.verifySignature(sig, fileName: "Keepfront-1.1.0.zip", sha256: hash), "a different key's signature fails against the real key")
    check(Data(base64Encoded: ReleaseCheck.publicKey)?.count == 32, "embedded public key is a real Ed25519 key")
}

do {
    let now = Date()
    check(ProtectionStatus.of(level: .medium, pausedUntil: nil, now: now) == .on(.medium), "fresh install reads as protected at Medium")
    check(SettingsData().level == .medium, "default level is Medium, protection on from the first launch")
    check(ProtectionStatus.of(level: .medium, pausedUntil: nil, now: now).isProtected, "on counts as protected")
    check(ProtectionStatus.of(level: .off, pausedUntil: nil, now: now) == .off, "level off reads as off")
    check(ProtectionStatus.of(level: .off, pausedUntil: now.addingTimeInterval(60), now: now) == .off, "off wins over a pause")
    check(ProtectionStatus.of(level: .high, pausedUntil: now.addingTimeInterval(60), now: now) == .paused(until: now.addingTimeInterval(60)), "an active pause reads as paused")
    check(ProtectionStatus.of(level: .low, pausedUntil: now.addingTimeInterval(-60), now: now) == .on(.low), "an expired pause reads as on")
    check(!ProtectionStatus.paused(until: nil).isProtected, "paused is not protected")
}

do {
    let now = Date()
    let v102 = Version("1.0.2")!
    check(ReleaseCheck.shouldRecheckOnOpen(lastCheck: nil, now: now, automatic: true), "Settings re-checks when never checked")
    check(ReleaseCheck.shouldRecheckOnOpen(lastCheck: now.addingTimeInterval(-4 * 3600), now: now, automatic: true), "Settings re-checks a 4-hour-old answer")
    check(!ReleaseCheck.shouldRecheckOnOpen(lastCheck: now.addingTimeInterval(-600), now: now, automatic: true), "a fresh answer is not re-checked")
    check(!ReleaseCheck.shouldRecheckOnOpen(lastCheck: now.addingTimeInterval(-4 * 3600), now: now, automatic: false), "no network on open when automatic checks are off")
    check(ReleaseCheck.idleSummary(lastCheck: nil, lastSeen: nil, current: v102, now: now) == "Not checked yet", "never checked")
    check(ReleaseCheck.idleSummary(lastCheck: now.addingTimeInterval(-4 * 3600), lastSeen: "1.0.3", current: v102, now: now).hasPrefix("Version 1.0.3 is available"), "stale check still says an update is out")
    check(ReleaseCheck.idleSummary(lastCheck: now.addingTimeInterval(-4 * 3600), lastSeen: "1.0.2", current: v102, now: now).hasPrefix("Up to date"), "same version reads as up to date")
    check(ReleaseCheck.idleSummary(lastCheck: now.addingTimeInterval(-60), lastSeen: "1.0.1", current: v102, now: now).hasPrefix("Up to date"), "older release seen reads as up to date")
    check(ReleaseCheck.idleSummary(lastCheck: now.addingTimeInterval(-60), lastSeen: nil, current: v102, now: now).contains("didn’t finish"), "a failed last check says so")
    let decoded = try! JSONDecoder().decode(SettingsData.self, from: Data(#"{"lastSeenVersion":"1.0.3"}"#.utf8))
    check(decoded.lastSeenVersion == "1.0.3", "last seen version is saved")
    let junk = try! JSONDecoder().decode(SettingsData.self, from: Data(#"{"lastSeenVersion":"1.0.3; rm"}"#.utf8))
    check(junk.lastSeenVersion == nil, "a malformed saved version is dropped")
}

// MARK: Hand-backs (1.0.4: Tucker's 2026-12-23 log)

do {
    let claude = AppKey("com.anthropic.claudefordesktop")
    let cleanshot = AppKey("pl.maketheweb.cleanshotx")
    let login = AppKey("com.apple.loginwindow")
    // CleanShot X (a menu bar tool): opened by shortcut, keys pressed in its overlay, then macOS returns you to Claude.
    let handBack: (inout Activation) -> Void = {
        $0.app = claude; $0.previous = cleanshot; $0.beforePrevious = claude; $0.previousIsAccessory = true
        $0.lastKey = 99.8; $0.lastPointer = 90
    }
    check(medium.decide(act(handBack)) == .allow(.handBack), "a menu bar tool handing you back to the app you were in is allowed")
    check(high.decide(act(handBack)) == .allow(.handBack), "the hand-back is allowed at High too")
    check(medium.decide(act { handBack(&$0); $0.hasVisibleWindow = false }) == .allow(.handBack), "even with no visible window yet")
    check(medium.decide(act { handBack(&$0); $0.app = browser }) == .block(.typing),
          "a different app jumping in after you typed in the tool is still held back")
    check(medium.decide(act { handBack(&$0); $0.previousIsAccessory = false }) == .block(.typing),
          "a regular app's previous app grabbing focus back while you type is still held back")
    check(medium.decide(act { handBack(&$0); $0.beforePrevious = nil }) == .block(.typing), "unknown history fails to the normal rules")
    check(policy(.medium, rules: [claude: .never]).decide(act(handBack)) == .block(.never), "Never still means never")

    // Unlocking the Mac or a password prompt: the password keys aren't typing; Finder (no window) comes back.
    let unlock: (inout Activation) -> Void = {
        $0.app = AppKey("com.apple.finder"); $0.previous = login; $0.previousInSystemLocation = true
        $0.lastKey = 99.7; $0.hasVisibleWindow = false
    }
    check(medium.decide(act(unlock)) == .allow(.afterPrompt), "the app you land on after unlocking is allowed")
    check(medium.decide(act { unlock(&$0); $0.previous = AppKey("com.apple.coreautha") }) == .allow(.afterPrompt), "after a Touch ID or password sheet")
    check(medium.decide(act { unlock(&$0); $0.previousInSystemLocation = false }) == .block(.invisible),
          "a look-alike bundle id outside the system folders gets no pass")
}

print("\(checks - failures)/\(checks) checks passed")
exit(failures == 0 ? 0 : 1)

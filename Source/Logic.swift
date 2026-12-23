// Keepfront's pure logic: the focus policy, rules, flapping guard, history statistics, CSV, pausing,
// versions and release checks. No AppKit here, so all of it is unit tested (Tests/main.swift).

import CryptoKit
import Foundation

// MARK: - Levels and rules

/// The one-line state shown at the top of Settings, so the first thing you see says whether you're covered.
enum ProtectionStatus: Equatable, Sendable {
    case on(Level), paused(until: Date?), off

    static func of(level: Level, pausedUntil: Date?, now: Date) -> ProtectionStatus {
        if level == .off { return .off }
        if let until = pausedUntil, until > now { return .paused(until: until) }
        return .on(level)
    }

    var isProtected: Bool { if case .on = self { return true } else { return false } }

    var title: String {
        switch self {
        case .on(let level): "You’re protected · \(level.title)"
        case .paused: "Protection is paused"
        case .off: "Protection is off"
        }
    }

    var detail: String {
        switch self {
        case .on: "Nothing to set up. Keep working; if an app tries to jump in front while you type, Keepfront puts you back."
        case .paused(let until):
            until.map { "Back on at \($0.formatted(date: .omitted, time: .shortened))." } ?? "Resume it from the menu bar icon."
        case .off: "Pick a level below to turn it on."
        }
    }
}

enum Level: String, Codable, CaseIterable, Sendable, Identifiable {
    case off, low, medium, high
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        }
    }

    var summary: String {
        switch self {
        case .off: "Apps come forward whenever they like."
        case .low: "Apps can’t jump in front while you’re typing."
        case .medium: "Low, plus apps you launch wait if you’ve moved on to something else."
        case .high: "Nothing comes forward unless you ask for it: a click, ⌘-Tab, the Dock, a launcher or the Keepfront shortcut."
        }
    }
}

enum Rule: String, Codable, CaseIterable, Sendable {
    case allow, follow, never

    var title: String {
        switch self {
        case .allow: "Always allow"
        case .follow: "Follow level"
        case .never: "Never"
        }
    }
}

/// How Keepfront names an app in rules and history: its bundle id, or its path when it has none.
struct AppKey: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    let raw: String
    init(_ raw: String) { self.raw = raw }
    init?(bundleID: String?, path: String?) {
        if let b = bundleID, !b.isEmpty { raw = b } else if let p = path, p.hasPrefix("/") { raw = p } else { return nil }
    }
    var description: String { raw }
    static func < (a: AppKey, b: AppKey) -> Bool { a.raw < b.raw }
}

/// Apps Keepfront never holds back, whatever the level or rule.
enum BuiltIn {
    /// Password and authorization prompts, the login window and the screen saver.
    static let system: Set<String> = [
        "com.apple.SecurityAgent", "com.apple.coreautha", "com.apple.coreauthd", "com.apple.CoreAuthentication.UIAgent",
        "com.apple.LocalAuthentication.UIAgent", "com.apple.loginwindow", "com.apple.ScreenSaver.Engine",
        "com.apple.screensaver", "com.apple.UserNotificationCenter", "com.apple.security.KeychainCircle.UI",
        "com.apple.systemuiserver", "com.apple.dock", "com.apple.controlcenter", "com.apple.notificationcenterui",
        "com.apple.WindowManager", "com.apple.screencaptureui", "com.apple.accessibility.universalAccessAuthWarn",
        "com.apple.CoreServicesUIAgent", "com.apple.ctkahp", "com.apple.AuthenticationServicesCore.AuthenticationServicesAgent",
        "com.apple.PIPAgent", "com.apple.TextInputMenuAgent", "com.apple.TextInputSwitcher", "com.apple.CharacterPaletteIM",
        "com.apple.PressAndHold", "com.apple.inputmethod.EmojiFunctionRowItem", "com.apple.Passwords.MenuBarExtra",
        "com.apple.wifi.WiFiAgent", "com.apple.BluetoothUIServer",
    ]
    /// Launchers: anything they open is something you asked for.
    static let launchers: Set<String> = [
        "com.apple.Spotlight", "com.raycast.macos", "com.runningwithcrayons.Alfred", "com.runningwithcrayons.Alfred-3",
        "at.obdev.LaunchBar", "com.apple.launchpad.launcher", "com.apple.apps.launcher", "com.sindresorhus.Supercharge",
        "com.lwouis.alt-tab-macos", "com.hegenberg.BetterTouchTool", "com.contexts.Contexts", "com.manytricks.Witch",
    ]
    static let keepfront = "io.github.runtuck.keepfront"

    static func isSystem(_ key: AppKey?) -> Bool { key.map { system.contains($0.raw) } ?? false }
    static func isLauncher(_ key: AppKey?) -> Bool { key.map { launchers.contains($0.raw) } ?? false }

    /// What a built-in app shows as in Settings › Apps.
    static func note(for key: AppKey) -> String? {
        if key.raw == keepfront { return "Keepfront itself" }
        if launchers.contains(key.raw) { return "Launcher, always allowed" }
        if system.contains(key.raw) { return "System prompt, always allowed" }
        return nil
    }
}

// MARK: - The policy

/// Where the most recent click landed, worked out at click time from the window under the pointer.
enum ClickTarget: String, Codable, Sendable {
    case none          // no click known
    case thisApp       // a window of the app coming forward
    case dock          // the Dock (an app icon, Launchpad, a stack)
    case systemUI      // the menu bar, Control Center, a notification banner
    case keepfront     // Keepfront's own pill or menu
    case otherApp      // some other app's window, such as a link in your browser
}

/// Everything the policy needs to know about one app coming forward. Times are seconds on one monotonic clock.
struct Activation: Sendable {
    var app: AppKey?
    var previous: AppKey?
    /// The app that was in front has quit or hidden, so macOS picked the next one itself.
    var previousGone = false
    var now: Double
    var lastKey: Double?
    var lastPointer: Double?       // mouse button down, or a trackpad gesture
    var clickTarget: ClickTarget = .none
    var lastModifier: Double?      // last time ⌘, ⌃ or ⌥ was seen held
    var modifierHeldNow = false
    /// Last modifier key change (press or release), from the system's own event timing.
    var lastFlagsChange: Double?
    /// Last time a launcher's panel (Spotlight, Raycast, Alfred…) was seen on screen.
    var lastLauncher: Double?
    /// Last time this app had a panel of its own on screen while you typed (a quick-entry box, a search bar):
    /// your keys were going to it, so its main window coming forward is not a steal.
    var lastOwnPanel: Double?
    /// Last time you scrolled or used a trackpad gesture: your hands left the keyboard.
    var lastScroll: Double?
    /// Last time the Space changed (a swipe between desktops or full-screen apps, Mission Control).
    var lastSpaceChange: Double?
    /// The app's bundle lives in a system location (/System, /usr, /Library/Apple), so a system bundle id can be trusted.
    var appInSystemLocation = false
    /// The same for the app that was in front (the login window, a password prompt).
    var previousInSystemLocation = false
    /// The app that was in front has no Dock icon (a menu bar or overlay tool: a screenshot tool, a notch panel,
    /// dictation, a quick-entry box). Typing in it and then landing back where you were is not a steal.
    var previousIsAccessory = false
    /// The app that was in front before `previous`.
    var beforePrevious: AppKey?
    /// Keepfront's own shortcut, or Go in the pill, for this app.
    var lastGo: Double?
    /// nil when unknown or not checked (such as right after a launch, before windows appear).
    var hasVisibleWindow: Bool?
    /// Set for the first time an app comes forward after launching, within the launch rule's horizon.
    var launch: LaunchFacts?
}

struct LaunchFacts: Sendable, Equatable {
    var at: Double
    /// You clicked, typed or used a launcher just before it launched.
    var userTriggered: Bool
    /// You typed, or clicked in another app, after it launched.
    var inputSince: Bool
}

enum AllowReason: String, Codable, Sendable {
    case off, paused, keepfront, system, sameApp, previousGone
    case go, ruleAllow, launcher, clickedIt, click, shortcut, launchedByYou, notTyping, spaceSwitch
    case afterPrompt, handBack

    var label: String {
        switch self {
        case .off: "Protection off"
        case .paused: "Paused"
        case .keepfront: "Keepfront"
        case .system: "System prompt"
        case .sameApp: "Same app"
        case .previousGone: "Previous app closed"
        case .go: "You pressed Go"
        case .ruleAllow: "Always allowed"
        case .launcher: "Opened from a launcher"
        case .clickedIt: "You clicked it"
        case .click: "Followed your click"
        case .shortcut: "⌘-Tab or a shortcut"
        case .launchedByYou: "You launched it"
        case .notTyping: "You weren’t typing"
        case .spaceSwitch: "You switched Spaces"
        case .afterPrompt: "Back from a password prompt"
        case .handBack: "Back from a quick tool"
        }
    }
}

enum BlockReason: String, Codable, Sendable {
    case typing, invisible, launchWait, notYou, never

    var label: String {
        switch self {
        case .typing: "You were typing"
        case .invisible: "No visible window"
        case .launchWait: "You’d moved on since launching it"
        case .notYou: "You didn’t ask for it"
        case .never: "Set to Never"
        }
    }
}

enum Verdict: Equatable, Sendable {
    case allow(AllowReason)
    case block(BlockReason)

    var isBlock: Bool { if case .block = self { return true } else { return false } }
    var label: String {
        switch self {
        case .allow(let r): r.label
        case .block(let r): r.label
        }
    }
    var code: String {
        switch self {
        case .allow(let r): r.rawValue
        case .block(let r): r.rawValue
        }
    }
}

struct Policy: Sendable {
    var level: Level = .medium
    var paused = false
    /// A keystroke this recent means you're typing.
    var typingWindow: Double = 1.5
    var rules: [AppKey: Rule] = [:]

    /// How recent a click or gesture must be to explain an app coming forward.
    static let clickWindow: Double = 2.0
    /// How recent ⌘, ⌃ or ⌥ must be to count as ⌘-Tab or a shortcut.
    static let modifierWindow: Double = 0.8
    /// How long a Go (shortcut or pill button) lets its app come forward.
    static let goWindow: Double = 3.0
    /// How recent a launcher panel must be to explain an app coming forward.
    static let launcherWindow: Double = 1.2
    /// At High, a click on some other app only explains an app coming forward this quickly.
    static let highClickWindow: Double = 1.0
    /// How close to a Space change an app coming forward counts as part of it.
    static let spaceWindow: Double = 1.0
    static let typingRange: ClosedRange<Double> = 0.5...5.0

    func rule(for key: AppKey?) -> Rule {
        guard let key else { return .follow }
        if BuiltIn.launchers.contains(key.raw) { return .allow }
        return rules[key] ?? .follow
    }

    func decide(_ a: Activation) -> Verdict {
        if a.app?.raw == BuiltIn.keepfront { return .allow(.keepfront) }
        if BuiltIn.isSystem(a.app) && a.appInSystemLocation { return .allow(.system) }
        if level == .off { return .allow(.off) }
        if paused { return .allow(.paused) }
        guard let previous = a.previous, previous != a.app else { return .allow(.sameApp) }
        if let go = a.lastGo, a.now - go <= Policy.goWindow, a.now >= go { return .allow(.go) }

        let rule = rule(for: a.app)
        if rule == .allow { return .allow(.ruleAllow) }
        if BuiltIn.isLauncher(previous) { return .allow(.launcher) }
        if rule != .never {
            // You typed a password or unlocked the Mac; macOS hands the front back. Those keys weren't typing in an app.
            if BuiltIn.isSystem(previous) && a.previousInSystemLocation { return .allow(.afterPrompt) }
            // A menu bar or overlay tool you used for a moment (CleanShot, a notch panel, dictation) returns you to
            // the app you were in. Its keys (Return, Escape, a name for the file) were for the tool.
            if a.previousIsAccessory, let back = a.beforePrevious, back == a.app { return .allow(.handBack) }
        }
        if let l = a.lastLauncher, a.now - l >= 0, a.now - l <= Policy.launcherWindow { return .allow(.launcher) }
        if let l = a.lastOwnPanel, a.now - l >= 0, a.now - l <= Policy.launcherWindow { return .allow(.launcher) }
        // Swiping to another desktop or full-screen app, or picking one in Mission Control, changes the Space.
        if let sp = a.lastSpaceChange, abs(a.now - sp) <= Policy.spaceWindow { return .allow(.spaceSwitch) }
        if a.previousGone { return .allow(.previousGone) }

        let keyAge = a.lastKey.map { a.now - $0 }
        let pointerAge = a.lastPointer.map { a.now - $0 }
        // A click counts when it is your latest input: typing after it means you moved on.
        let clickRecent = pointerAge.map { $0 >= 0 && $0 <= Policy.clickWindow } == true
            && (a.lastKey == nil || a.lastPointer! >= a.lastKey!)
        let clickedIt = clickRecent && [.thisApp, .dock, .systemUI].contains(a.clickTarget)
        // ⌘-Tab switches when ⌘ is released, so a modifier change newer than the last key also counts.
        let flagsAfterKey = a.lastFlagsChange.map { f in a.now - f >= 0 && a.now - f <= Policy.modifierWindow && (a.lastKey.map { f >= $0 } ?? true) } == true
        let shortcut = a.modifierHeldNow || flagsAfterKey
            || a.lastModifier.map { a.now - $0 >= 0 && a.now - $0 <= Policy.modifierWindow } == true
        // Typing means a key is your latest input: a click, scroll, gesture, modifier press or Space change after it
        // means you moved on, so Keepfront stays out of the way (when unsure, allow).
        let typing = keyAge.map { $0 >= 0 && $0 <= typingWindow } == true && a.lastKey.map { k in
            [a.lastPointer, a.lastScroll, a.lastFlagsChange, a.lastSpaceChange].allSatisfy { t in t.map { $0 <= k } ?? true }
        } == true

        if rule == .never {
            if clickedIt { return .allow(.clickedIt) }
            if shortcut { return .allow(.shortcut) }
            return .block(.never)
        }
        if clickedIt { return .allow(.clickedIt) }
        // A click elsewhere (a link, a button) explains an app coming forward; at High only a very recent one.
        if clickRecent && a.clickTarget != .keepfront && (level != .high || pointerAge! <= Policy.highClickWindow) { return .allow(.click) }
        if shortcut { return .allow(.shortcut) }
        // Something you started from the keyboard (Return in Terminal on `open -a`): launched after your last key.
        if let launch = a.launch, launch.userTriggered, !launch.inputSince, let k = a.lastKey, k <= launch.at { return .allow(.launchedByYou) }
        if typing { return .block(a.hasVisibleWindow == false ? .invisible : .typing) }

        if level >= .medium, let launch = a.launch, launch.inputSince { return .block(.launchWait) }
        if let launch = a.launch, launch.userTriggered, !launch.inputSince { return .allow(.launchedByYou) }
        // At High, nothing comes forward on its own; a window-less grab is called out as such.
        if level == .high { return .block(a.hasVisibleWindow == false ? .invisible : .notYou) }
        return .allow(.notTyping)
    }
}

extension Level: Comparable {
    private var rank: Int { Level.allCases.firstIndex(of: self)! }
    static func < (a: Level, b: Level) -> Bool { a.rank < b.rank }
}

// MARK: - Flapping guard

/// Counts blocks per app over the last minute. Past the limit an app is "flapping": it collapses to one pill
/// entry, Keepfront suggests Never, and restores switch to hiding the app.
struct FlapGuard: Sendable {
    var limit = 5
    var window: Double = 60
    private(set) var events: [AppKey: [Double]] = [:]

    init(limit: Int = 5, window: Double = 60) { self.limit = limit; self.window = window }

    /// Records a block and returns how many the app has made in the window, this one included.
    @discardableResult
    mutating func record(_ key: AppKey, at now: Double) -> Int {
        var list = (events[key] ?? []).filter { now - $0 < window && $0 <= now }
        list.append(now)
        if list.count > 200 { list.removeFirst(list.count - 200) }
        events[key] = list
        return list.count
    }

    func count(_ key: AppKey, at now: Double) -> Int {
        (events[key] ?? []).filter { now - $0 < window && $0 <= now }.count
    }

    func isFlapping(_ key: AppKey, at now: Double) -> Bool { count(key, at: now) > limit }

    mutating func forget(_ key: AppKey) { events[key] = nil }
}

/// Keeps Keepfront from fighting an app in a tight loop: at most `burst` restores in any `per` seconds.
struct RestoreLimiter: Sendable {
    var burst = 8
    var per: Double = 2
    private var times: [Double] = []

    init(burst: Int = 8, per: Double = 2) { self.burst = burst; self.per = per }

    mutating func allow(at now: Double) -> Bool {
        times = times.filter { now - $0 < per && $0 <= now }
        guard times.count < burst else { return false }
        times.append(now)
        return true
    }
}

// MARK: - The attention queue (the pill)

struct Attention: Equatable, Sendable, Identifiable {
    var id: AppKey { key }
    let key: AppKey
    var name: String
    var pid: Int32
    var tries: Int
    var first: Date
    var last: Date
    var reason: BlockReason
    var flapping: Bool
}

/// Apps that wanted your attention and were held back. One entry per app, newest first.
struct AttentionQueue: Sendable {
    private(set) var items: [Attention] = []
    static let maxItems = 12

    mutating func add(key: AppKey, name: String, pid: Int32, reason: BlockReason, at date: Date, flapping: Bool) {
        if let i = items.firstIndex(where: { $0.key == key }) {
            var item = items.remove(at: i)
            item.tries += 1; item.last = date; item.pid = pid; item.reason = reason; item.name = name
            item.flapping = item.flapping || flapping
            items.insert(item, at: 0)
        } else {
            items.insert(Attention(key: key, name: name, pid: pid, tries: 1, first: date, last: date, reason: reason, flapping: flapping), at: 0)
            if items.count > AttentionQueue.maxItems { items.removeLast(items.count - AttentionQueue.maxItems) }
        }
    }

    mutating func remove(_ key: AppKey) { items.removeAll { $0.key == key } }
    mutating func removeAll() { items.removeAll() }
    /// Drops apps that quit.
    mutating func keep(runningPIDs: Set<Int32>) { items.removeAll { !runningPIDs.contains($0.pid) } }
    var first: Attention? { items.first }
    var isEmpty: Bool { items.isEmpty }
}

// MARK: - History

struct HistoryEntry: Codable, Equatable, Sendable, Identifiable {
    var id: UUID = UUID()
    var date: Date
    var app: AppKey
    var name: String
    var from: String?
    var blocked: Bool
    var reason: String   // AllowReason or BlockReason raw value
    var level: Level

    var reasonLabel: String {
        if blocked { return BlockReason(rawValue: reason)?.label ?? reason }
        return AllowReason(rawValue: reason)?.label ?? reason
    }
}

struct Offender: Equatable, Sendable {
    let app: AppKey
    let name: String
    let count: Int
}

enum HistoryMath {
    static let retentionDays = 30
    static let maxEntries = 20_000

    /// Entries newer than the retention period, capped to the newest `maxEntries`, oldest first.
    static func pruned(_ entries: [HistoryEntry], now: Date, calendar: Calendar = .current) -> [HistoryEntry] {
        let cutoff = calendar.date(byAdding: .day, value: -retentionDays, to: now) ?? now.addingTimeInterval(-30 * 86_400)
        var kept = entries.filter { $0.date >= cutoff && $0.date <= now.addingTimeInterval(86_400) }
        // Over the cap, drop the oldest allowed switches first: blocks are what the statistics need.
        if kept.count > maxEntries {
            var extra = kept.count - maxEntries
            kept = kept.filter { e in
                if extra > 0 && !e.blocked { extra -= 1; return false }
                return true
            }
            if kept.count > maxEntries { kept.removeFirst(kept.count - maxEntries) }
        }
        return kept
    }

    static func blockedCount(_ entries: [HistoryEntry], since: Date) -> Int {
        entries.reduce(0) { $0 + ($1.blocked && $1.date >= since ? 1 : 0) }
    }

    static func startOfToday(_ now: Date, calendar: Calendar = .current) -> Date { calendar.startOfDay(for: now) }

    static func startOfWeek(_ now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
    }

    /// Apps with the most blocks since `since`, most first, ties by name.
    static func topOffenders(_ entries: [HistoryEntry], since: Date, limit: Int = 5) -> [Offender] {
        var counts: [AppKey: (String, Int)] = [:]
        for e in entries where e.blocked && e.date >= since {
            let c = counts[e.app]?.1 ?? 0
            counts[e.app] = (e.name, c + 1)
        }
        // Spelled out step by step: older compilers time out type-checking this as one chained expression.
        var offenders: [Offender] = []
        for (app, value) in counts {
            offenders.append(Offender(app: app, name: value.0, count: value.1))
        }
        offenders.sort { (a: Offender, b: Offender) -> Bool in
            if a.count != b.count { return a.count > b.count }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        return Array(offenders.prefix(limit))
    }

    /// Blocks per day for the last `days` days, oldest first.
    static func dailyBlocks(_ entries: [HistoryEntry], now: Date, days: Int = 7, calendar: Calendar = .current) -> [(Date, Int)] {
        let today = calendar.startOfDay(for: now)
        return (0..<days).reversed().map { back in
            let day = calendar.date(byAdding: .day, value: -back, to: today)!
            let next = calendar.date(byAdding: .day, value: 1, to: day)!
            return (day, entries.filter { $0.blocked && $0.date >= day && $0.date < next }.count)
        }
    }

    // CSV (RFC 4180), with formula-looking cells defused so spreadsheets don't run them.
    static func csv(_ entries: [HistoryEntry]) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        var out = "time,app,app_id,from,result,reason,level\r\n"
        for e in entries {
            let fields = [iso.string(from: e.date), e.name, e.app.raw, e.from ?? "", e.blocked ? "blocked" : "allowed", e.reasonLabel, e.level.title]
            out += fields.map(csvField).joined(separator: ",") + "\r\n"
        }
        return out
    }

    static func csvField(_ s: String) -> String {
        var v = s
        // Unicode scalars, not Characters: "\r\n" is one Character in Swift and would slip past a Character check.
        if let first = v.unicodeScalars.first, "=+-@\t\r\n".unicodeScalars.contains(first) { v = "'" + v }
        if v.unicodeScalars.contains(where: { ",\"\r\n;\t".unicodeScalars.contains($0) }) {
            v = "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return v
    }
}

// MARK: - App names

enum AppName {
    /// Makes an app's self-chosen name safe to show and store: no control, format or bidi characters,
    /// whitespace collapsed, at most 64 characters.
    static func clean(_ raw: String?) -> String {
        guard let raw else { return "An app" }
        var scalars = String.UnicodeScalarView()
        for u in raw.unicodeScalars.prefix(2000) {
            switch u.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: scalars.append(" ")
            default: scalars.append(u)
            }
        }
        let collapsed = String(scalars).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let capped = collapsed.count > 64 ? String(collapsed.prefix(63)) + "…" : collapsed
        return capped.isEmpty ? "An app" : capped
    }
}

// MARK: - Pausing

enum PauseChoice: String, CaseIterable, Sendable {
    case fifteen, hour, tomorrow

    var title: String {
        switch self {
        case .fifteen: "For 15 Minutes"
        case .hour: "For 1 Hour"
        case .tomorrow: "Until Tomorrow Morning"
        }
    }

    /// When the pause ends. "Tomorrow morning" is the next 6:00 AM at least an hour away.
    func until(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .fifteen: return now.addingTimeInterval(15 * 60)
        case .hour: return now.addingTimeInterval(3600)
        case .tomorrow:
            var next = calendar.nextDate(after: now, matching: DateComponents(hour: 6, minute: 0, second: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(86_400)
            if next.timeIntervalSince(now) < 3600 { next = calendar.date(byAdding: .day, value: 1, to: next) ?? next }
            return next
        }
    }
}

// MARK: - Settings file

struct SettingsData: Codable, Equatable, Sendable {
    var level: Level = .medium
    var typingWindow: Double = 1.5
    var silent = false
    var autoCheckUpdates = true
    var lastUpdateCheck: Date?
    /// The newest version the last check saw ("1.0.3"), or nil if it failed or never ran. Kept so Settings can say
    /// what the last check found after a relaunch, not just when it ran.
    var lastSeenVersion: String?
    var pausedUntil: Date?
    var flapLimit = 5
    var hotkeyEnabled = true
    var showCount = true
    var onboarded = false

    init() {}

    // Tolerant decoding: a missing or bad field falls back to its default instead of losing the whole file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        let base = SettingsData()
        level = get(.level, base.level)
        typingWindow = min(max(get(.typingWindow, base.typingWindow), Policy.typingRange.lowerBound), Policy.typingRange.upperBound)
        if !typingWindow.isFinite { typingWindow = base.typingWindow }
        silent = get(.silent, base.silent)
        autoCheckUpdates = get(.autoCheckUpdates, base.autoCheckUpdates)
        lastUpdateCheck = get(.lastUpdateCheck, base.lastUpdateCheck)
        lastSeenVersion = get(.lastSeenVersion, base.lastSeenVersion).flatMap { Version($0)?.description }
        pausedUntil = get(.pausedUntil, base.pausedUntil)
        flapLimit = min(max(get(.flapLimit, base.flapLimit), 2), 30)
        hotkeyEnabled = get(.hotkeyEnabled, base.hotkeyEnabled)
        showCount = get(.showCount, base.showCount)
        onboarded = get(.onboarded, base.onboarded)
    }
}

struct RuleEntry: Codable, Equatable, Sendable {
    var app: AppKey
    var name: String
    var path: String?
    var rule: Rule
}

enum RulesFile {
    static func decode(_ data: Data) -> [RuleEntry] {
        guard data.count < 2_000_000, let list = try? JSONDecoder().decode([LossyRule].self, from: data) else { return [] }
        var seen = Set<AppKey>()
        return list.compactMap(\.value).filter { !$0.app.raw.isEmpty && $0.app.raw.count < 1024 && seen.insert($0.app).inserted }
    }

    private struct LossyRule: Decodable {
        let value: RuleEntry?
        init(from decoder: Decoder) throws { value = try? RuleEntry(from: decoder) }
    }
}

enum HistoryFile {
    static func decode(_ data: Data) -> [HistoryEntry] {
        guard data.count < 50_000_000 else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let list = try? decoder.decode([Lossy].self, from: data) else { return [] }
        return list.compactMap(\.value).sorted { $0.date < $1.date }
    }

    static func encode(_ entries: [HistoryEntry]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(entries)
    }

    private struct Lossy: Decodable {
        let value: HistoryEntry?
        init(from decoder: Decoder) throws { value = try? HistoryEntry(from: decoder) }
    }
}

// MARK: - Versions and releases

struct Version: Comparable, Equatable, Sendable, CustomStringConvertible {
    let major: Int, minor: Int, patch: Int

    init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") { s.removeFirst() }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var nums: [Int] = []
        for p in parts {
            guard !p.isEmpty, p.count <= 6, p.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(p) else { return nil }
            nums.append(n)
        }
        major = nums[0]; minor = nums[1]; patch = nums[2]
    }

    static func < (a: Version, b: Version) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    var description: String { "\(major).\(minor).\(patch)" }
}

struct ReleaseInfo: Equatable, Sendable {
    let version: Version
    let pageURL: URL
    let zipURL: URL
    let checksumURL: URL
    let signatureURL: URL
}

enum ReleaseCheck {
    static let apiURL = URL(string: "https://api.github.com/repos/runtuck/keepfront/releases/latest")!
    static let downloadPrefix = "https://github.com/runtuck/keepfront/releases/download/"
    static let pagePrefix = "https://github.com/runtuck/keepfront/releases/"
    static let releasesPage = URL(string: "https://github.com/runtuck/keepfront/releases")!

    /// Parses GitHub's latest-release JSON. Only accepts a plain vX.Y.Z tag, the expected asset names and
    /// download links inside this repository's releases.
    static func parse(_ data: Data) -> ReleaseInfo? {
        guard data.count < 2_000_000,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, tag.hasPrefix("v"),
              let version = Version(tag),
              (json["draft"] as? Bool) != true, (json["prerelease"] as? Bool) != true,
              let page = json["html_url"] as? String, page.hasPrefix(pagePrefix), let pageURL = URL(string: page),
              let assets = json["assets"] as? [[String: Any]]
        else { return nil }
        let zipName = "Keepfront-\(version).zip"
        func url(named name: String) -> URL? {
            guard let asset = assets.first(where: { ($0["name"] as? String) == name }),
                  let link = asset["browser_download_url"] as? String,
                  link == downloadPrefix + "v\(version)/" + name
            else { return nil }
            return URL(string: link)
        }
        guard let zip = url(named: zipName), let sum = url(named: zipName + ".sha256"),
              let sig = url(named: zipName + ".sig") else { return nil }
        return ReleaseInfo(version: version, pageURL: pageURL, zipURL: zip, checksumURL: sum, signatureURL: sig)
    }

    /// The maintainer's release signing key (Ed25519). Updates are only installed when their signature checks
    /// out against it, so a release swapped on GitHub by someone else is refused. See Tools/sign_release.swift.
    static let publicKey = "/c3kKlPFWgE/gE8muF4nDJOouuAuHntREj/oqllAFnw="

    /// What a release signature covers: the zip's name (so its version) and its SHA-256.
    static func signedMessage(fileName: String, sha256: String) -> Data {
        Data("keepfront-release-v1\n\(fileName)\n\(sha256.lowercased())\n".utf8)
    }

    static func verifySignature(_ signatureText: String, fileName: String, sha256: String, publicKey: String = publicKey) -> Bool {
        guard signatureText.utf8.count < 512,
              let sig = Data(base64Encoded: signatureText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else { return false }
        return key.isValidSignature(sig, for: signedMessage(fileName: fileName, sha256: sha256))
    }

    /// Hosts a download may be redirected to.
    static let allowedHosts: Set<String> = ["github.com", "api.github.com", "objects.githubusercontent.com",
                                            "release-assets.githubusercontent.com"]

    static func isAllowedRedirect(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return allowedHosts.contains(host)
    }

    /// Reads a `shasum -a 256` line ("<64 hex>  Keepfront-1.0.0.zip") and returns the lowercase hash.
    static func checksum(from text: String, fileName: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let hash = parts[0].lowercased()
            let name = parts[1].hasPrefix("*") ? String(parts[1].dropFirst()) : String(parts[1])
            guard name == fileName, hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { continue }
            return hash
        }
        return nil
    }

    /// Opening Settings re-checks when automatic checks are on and the last check is over an hour old (or never ran),
    /// so the Updates row shows a current answer. It only updates the row; it never opens anything.
    static func shouldRecheckOnOpen(lastCheck: Date?, now: Date, automatic: Bool) -> Bool {
        automatic && isDue(lastCheck: lastCheck, now: now, interval: 3600)
    }

    /// What the Updates row says when no check is running in this launch: when the last check ran and what it found.
    static func idleSummary(lastCheck: Date?, lastSeen: String?, current: Version, now: Date) -> String {
        guard let lastCheck else { return "Not checked yet" }
        let when = lastCheck.formatted(.relative(presentation: .named, unitsStyle: .wide))
        guard let seen = lastSeen.flatMap(Version.init) else { return "Last check \(when) didn’t finish" }
        return seen > current ? "Version \(seen) is available · checked \(when)" : "Up to date · checked \(when)"
    }

    static func isDue(lastCheck: Date?, now: Date, interval: TimeInterval = 86_400) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval || lastCheck > now
    }
}

// MARK: - Window geometry (pure parts of the invisible-window guard and click targets)

struct WindowFacts: Sendable, Equatable {
    var pid: Int32
    var layer: Int
    var alpha: Double
    var bounds: CGRectCodable
    var onScreen: Bool
}

/// CGRect without AppKit's Sendable caveats, top-left origin like Core Graphics window bounds.
struct CGRectCodable: Sendable, Equatable {
    var x: Double, y: Double, width: Double, height: Double
    func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px < x + width && py >= y && py < y + height }
}

enum WindowMath {
    /// A window you could actually see and type into: on screen, not transparent, bigger than a status item,
    /// and in a normal or floating layer.
    static func isVisible(_ w: WindowFacts) -> Bool {
        w.onScreen && w.alpha > 0.05 && w.bounds.width >= 40 && w.bounds.height >= 40 && w.layer >= 0 && w.layer < 1000
            && w.layer != 24 && w.layer != 25
    }

    static func hasVisibleWindow(pid: Int32, in windows: [WindowFacts]) -> Bool {
        windows.contains { $0.pid == pid && isVisible($0) }
    }

    /// Whether one of the app's windows exactly covers a whole display, as a full-screen app's window does in its own
    /// Space (a zoomed window stops at the menu bar, so it doesn't count). `displays` are in the same top-left
    /// coordinates as the window list.
    static func coversDisplay(pid: Int32, in windows: [WindowFacts], displays: [CGRectCodable]) -> Bool {
        windows.contains { w in
            w.pid == pid && w.layer == 0 && w.onScreen && w.alpha > 0.05 && displays.contains { d in
                abs(w.bounds.x - d.x) < 1 && abs(w.bounds.y - d.y) < 1
                    && abs(w.bounds.width - d.width) < 1 && abs(w.bounds.height - d.height) < 1
            }
        }
    }

    /// The owner of the frontmost window under a point. `windows` is front to back, as Core Graphics lists them.
    static func owner(at x: Double, _ y: Double, in windows: [WindowFacts]) -> (pid: Int32, layer: Int)? {
        // Nearly transparent windows (often click-through overlays) don't count as what you clicked.
        for w in windows where w.onScreen && w.alpha > 0.2 && w.bounds.contains(x, y) {
            return (w.pid, w.layer)
        }
        return nil
    }
}

// MARK: - Shortcut

enum GoShortcut {
    // ⌃⌥Space. Carbon modifier bits: control 1<<12, option 1<<11.
    static let keyCode: UInt32 = 49
    static let modifiers: UInt32 = (1 << 12) | (1 << 11)
    static let label = "⌃⌥Space"
}

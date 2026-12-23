// The engine: watches which app is in front, asks the policy, and puts you back when an app jumps in uninvited.

import AppKit
import Observation

@MainActor @Observable
final class Engine {
    let store: Store
    @ObservationIgnored let input = InputMonitor()

    private(set) var queue = AttentionQueue()
    /// Bumped whenever the queue gets a new block, so the pill knows to show itself.
    private(set) var attentionTick = 0
    /// False once macOS refused every way of switching back: Keepfront then only tells you who tried.
    private(set) var canRestore = true
    private(set) var lastRestoreMethod: String?
    /// Blocks today, kept up to date for the menu bar.
    private(set) var blockedToday = 0

    @ObservationIgnored private var previous: NSRunningApplication? {
        didSet {
            if oldValue?.processIdentifier != previous?.processIdentifier, let old = oldValue { beforePrevious = old }
        }
    }
    /// The app that was in front before `previous`, to recognize a tool handing you back.
    @ObservationIgnored private var beforePrevious: NSRunningApplication?
    @ObservationIgnored private var restoring: Restoring?
    @ObservationIgnored private var restoreToken = 0
    @ObservationIgnored private var consecutiveFailures = 0
    @ObservationIgnored private var suspended: [AppKey: Double] = [:]
    @ObservationIgnored private var lastLogged: [AppKey: Date] = [:]
    @ObservationIgnored private var launches: [pid_t: LaunchInfo] = [:]
    @ObservationIgnored private var goAllowance: [pid_t: Double] = [:]
    @ObservationIgnored private var flaps = FlapGuard()
    @ObservationIgnored private var limiter = RestoreLimiter()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var dayTimer: Timer?

    struct LaunchInfo {
        var at: Double
        var userTriggered: Bool
        var activated = false
    }

    /// How long after launching the launch rule still applies to an app's first trip to the front.
    static let launchHorizon: Double = 120

    init(store: Store) {
        self.store = store
        flaps = FlapGuard(limit: store.settings.flapLimit)
        recount()
    }

    var policy: Policy {
        var p = Policy()
        p.level = store.settings.level
        p.paused = isPaused
        p.typingWindow = store.settings.typingWindow
        p.rules = store.ruleMap
        return p
    }

    var isPaused: Bool {
        guard let until = store.settings.pausedUntil else { return false }
        return until > Date()
    }

    func start() {
        input.start()
        previous = NSWorkspace.shared.frontmostApplication
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app { self?.activated(app) } }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app { self?.launched(app) } }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app { self?.terminated(app) } }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.input.lastSpaceChange = InputMonitor.now() }
        })
        // Refresh the "blocked today" count at midnight and end pauses on time.
        dayTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.minuteTick() }
        }
        dayTimer?.tolerance = 20
    }

    func stop() {
        for o in observers { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        observers.removeAll()
        input.stop()
        dayTimer?.invalidate()
    }

    private func minuteTick() {
        recount()
        if let until = store.settings.pausedUntil, until <= Date() { store.settings.pausedUntil = nil }
        let now = InputMonitor.now()
        launches = launches.filter { now - $0.value.at < Engine.launchHorizon }
        goAllowance = goAllowance.filter { now - $0.value < Policy.goWindow }
        suspended = suspended.filter { $0.value > now }
        lastLogged = lastLogged.filter { Date().timeIntervalSince($0.value) < 60 }
    }

    func recount() {
        blockedToday = HistoryMath.blockedCount(store.history, since: HistoryMath.startOfToday(Date()))
    }

    // MARK: Events

    private func launched(_ app: NSRunningApplication) {
        let now = InputMonitor.now()
        let key = min(now - (input.lastKey ?? -1e9), now - (input.lastPointer ?? -1e9))
        let fromLauncher = BuiltIn.isLauncher(Engine.key(of: NSWorkspace.shared.frontmostApplication))
        launches[app.processIdentifier] = LaunchInfo(at: now, userTriggered: key < 3 || fromLauncher)
    }

    private func terminated(_ app: NSRunningApplication) {
        launches[app.processIdentifier] = nil
        goAllowance[app.processIdentifier] = nil
        if previous?.processIdentifier == app.processIdentifier { previous = nil }
        if let r = restoring, r.target == app.processIdentifier || r.thief == app.processIdentifier { restoring = nil }
        let running = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        queue.keep(runningPIDs: running)
    }

    static func key(of app: NSRunningApplication?) -> AppKey? {
        guard let app else { return nil }
        return AppKey(bundleID: app.bundleIdentifier, path: app.bundleURL?.path ?? app.executableURL?.path)
    }

    static func name(of app: NSRunningApplication) -> String {
        AppName.clean(app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent)
    }

    static func inSystemLocation(_ app: NSRunningApplication) -> Bool {
        guard let path = (app.bundleURL ?? app.executableURL)?.resolvingSymlinksInPath().path else { return false }
        return ["/System/", "/usr/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }

    func activated(_ app: NSRunningApplication) {
        let now = InputMonitor.now()
        let pid = app.processIdentifier
        defer { launches[pid]?.activated = true }

        if let r = restoring, now <= r.until {
            // Our own restore landing.
            if r.target == pid { finishRestore(success: true, method: r.step, front: app); return }
            // Hiding the app that jumped in can hand the front to another app for a moment: not a steal.
            if r.step == "hide", let hid = r.hidAt, now - hid < 0.3, pid != r.thief { return }
        }

        let prev = previous
        var a = Activation(app: Engine.key(of: app), previous: Engine.key(of: prev), now: now)
        a.appInSystemLocation = Engine.inSystemLocation(app)
        a.previousGone = prev.map { $0.isTerminated || $0.isHidden } ?? true
        a.previousInSystemLocation = prev.map(Engine.inSystemLocation) ?? false
        a.previousIsAccessory = prev.map { $0.activationPolicy != .regular } ?? false
        a.beforePrevious = beforePrevious.flatMap { $0.isTerminated ? nil : Engine.key(of: $0) }
        a.lastKey = input.lastKey
        a.lastPointer = input.lastPointer
        a.clickTarget = input.clickTarget(for: pid, pointer: a.lastPointer)
        a.modifierHeldNow = input.sampleModifiers(now)
        a.lastModifier = input.lastModifier
        a.lastFlagsChange = input.lastFlagsChange
        a.lastLauncher = input.lastLauncher
        a.lastOwnPanel = input.lastPanel(of: pid)
        a.lastScroll = input.lastScroll
        a.lastSpaceChange = input.lastSpaceChange
        a.lastGo = goAllowance[pid]
        if let l = launches[pid], !l.activated, now - l.at < Engine.launchHorizon {
            let inputSince = (a.lastKey.map { $0 > l.at + 0.05 } ?? false)
                || ((a.lastPointer.map { $0 > l.at + 0.05 } ?? false) && ![.thisApp, .dock].contains(a.clickTarget))
            a.launch = LaunchFacts(at: l.at, userTriggered: l.userTriggered, inputSince: inputSince)
        }
        // Freshly launched apps may not have drawn a window yet; don't judge them by it.
        let recentlyLaunched = launches[pid].map { now - $0.at < 15 } ?? false
        if !recentlyLaunched { a.hasVisibleWindow = WindowList.hasVisibleWindow(pid: pid) }

        let verdict = policy.decide(a)

        // An app with no visible window might be on its way from another Space (a swipe, Mission Control).
        // Look again shortly before bouncing it, and let it be if the Space changed meanwhile.
        if verdict == .block(.invisible) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                if let sp = self.input.lastSpaceChange, sp >= now - Policy.spaceWindow {
                    self.allowed(app, prev: prev, verdict: .allow(.spaceSwitch))
                } else if WindowList.hasVisibleWindow(pid: pid) {
                    self.allowed(app, prev: prev, verdict: .allow(.notTyping))
                } else {
                    self.block(app, prev: prev, reason: .invisible, now: InputMonitor.now())
                }
            }
            return
        }
        if case .block(let reason) = verdict {
            block(app, prev: prev, reason: reason, now: now)
            return
        }
        allowed(app, prev: prev, verdict: verdict)
    }

    private func allowed(_ app: NSRunningApplication, prev: NSRunningApplication?, verdict: Verdict) {
        cancelRestore()   // You chose this app: stop any restore still in flight.
        log(app, prev: prev, verdict: verdict)
        previous = app
        goAllowance[app.processIdentifier] = nil
        // It's in front now, so it no longer needs your attention.
        if let key = Engine.key(of: app), queue.items.contains(where: { $0.key == key }) { queue.remove(key) }
    }

    private func log(_ app: NSRunningApplication, prev: NSRunningApplication?, verdict: Verdict) {
        // Same-app, Keepfront, system prompt, off and paused switches aren't worth keeping.
        if case .allow(let r) = verdict, [.sameApp, .keepfront, .system, .off, .paused].contains(r) { return }
        guard let key = Engine.key(of: app) else { return }
        if verdict.isBlock {
            blockedToday += 1
            // An app in a loop gets one history entry every 10 seconds, not one per try.
            if let last = lastLogged[key], Date().timeIntervalSince(last) < 10, flaps.isFlapping(key, at: InputMonitor.now()) { return }
            lastLogged[key] = Date()
        }
        store.record(HistoryEntry(date: Date(), app: key, name: Engine.name(of: app), from: prev.map(Engine.name(of:)),
                                  blocked: verdict.isBlock, reason: verdict.code, level: store.settings.level))
    }

    private func block(_ thief: NSRunningApplication, prev: NSRunningApplication?, reason: BlockReason, now: Double) {
        guard let key = Engine.key(of: thief) else { previous = thief; return }
        let tries = flaps.record(key, at: now)
        let flapping = tries > store.settings.flapLimit
        log(thief, prev: prev, verdict: .block(reason))
        queue.add(key: key, name: Engine.name(of: thief), pid: thief.processIdentifier, reason: reason, at: Date(), flapping: flapping)
        attentionTick &+= 1

        // Nowhere to go back to (the previous app quit, or it was Keepfront's own Settings): just tell you.
        guard let prev, !prev.isTerminated, prev.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            previous = thief
            return
        }
        // An app in a tight loop: after the limiter steps in, stop fighting it for a while and only tell you.
        if let until = suspended[key], until > now { previous = thief; return }
        guard limiter.allow(at: now) else {
            if flapping { suspended[key] = now + 45 }
            previous = thief
            return
        }
        restore(to: prev, from: thief, preferHide: flapping)
    }

    // MARK: Restoring

    struct Restoring {
        var token: Int
        var target: pid_t
        var thief: pid_t
        var until: Double
        var step: String = ""
        var hidAt: Double?
    }

    /// Puts `target` back in front. Tries, in order: activating it on behalf of the app that jumped in, a plain
    /// activation, hiding the app that jumped in (macOS then brings back the app behind it), and asking
    /// LaunchServices to open the previous app. Each step is checked before the next; any choice you make
    /// meanwhile (an allowed switch, Go) cancels the rest.
    private func restore(to target: NSRunningApplication, from thief: NSRunningApplication, preferHide: Bool) {
        restoreToken &+= 1
        restoring = Restoring(token: restoreToken, target: target.processIdentifier, thief: thief.processIdentifier, until: InputMonitor.now() + 2)
        var steps: [(String, () -> Void)] = [
            ("activate-from", { _ = target.activate(from: thief, options: []) }),
            ("activate", { _ = target.activate(options: []) }),
            ("hide", { _ = thief.hide() }),
            ("open", {
                // Never relaunch an app that has quit.
                guard !target.isTerminated, NSRunningApplication(processIdentifier: target.processIdentifier) != nil,
                      let url = target.bundleURL else { return }
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                config.addsToRecentItems = false
                config.promptsUserIfNeeded = false
                config.createsNewApplicationInstance = false
                NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
            }),
        ]
        if preferHide, let i = steps.firstIndex(where: { $0.0 == "hide" }) { steps.insert(steps.remove(at: i), at: 0) }
        attempt(steps[...], token: restoreToken, target: target, thief: thief)
    }

    private func live(_ token: Int) -> Bool { restoring?.token == token }

    private func attempt(_ steps: ArraySlice<(String, () -> Void)>, token: Int, target: NSRunningApplication, thief: NSRunningApplication) {
        guard live(token) else { return }
        guard !target.isTerminated, let (name, run) = steps.first else {
            finishRestore(success: false, method: nil, front: NSWorkspace.shared.frontmostApplication)
            return
        }
        restoring?.step = name
        if name == "hide" { restoring?.hidAt = InputMonitor.now() }
        run()
        // Verify after a short wait; LaunchServices needs longer.
        let waits: [Double] = name == "open" ? [0.08, 0.2, 0.4] : [0.02, 0.06, 0.15]
        check(waits[...], name: name, rest: steps.dropFirst(), token: token, target: target, thief: thief)
    }

    private func check(_ waits: ArraySlice<Double>, name: String, rest: ArraySlice<(String, () -> Void)>, token: Int,
                       target: NSRunningApplication, thief: NSRunningApplication) {
        guard let wait = waits.first else {
            attempt(rest, token: token, target: target, thief: thief)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.live(token) else { return }
            let front = NSWorkspace.shared.frontmostApplication
            if front?.processIdentifier == target.processIdentifier {
                self.finishRestore(success: true, method: name, front: front)
                return
            }
            // After hiding, another app may be in front: move on to the next way back right away.
            if name == "hide", front?.processIdentifier != thief.processIdentifier {
                self.attempt(rest, token: token, target: target, thief: thief)
                return
            }
            self.check(waits.dropFirst(), name: name, rest: rest, token: token, target: target, thief: thief)
        }
    }

    private func finishRestore(success: Bool, method: String?, front: NSRunningApplication?) {
        restoring = nil
        if success {
            consecutiveFailures = 0
            canRestore = true
            lastRestoreMethod = method
        } else {
            consecutiveFailures += 1
            if consecutiveFailures >= 3 { canRestore = false }
        }
        if let front { previous = front }
    }

    private func cancelRestore() { restoring = nil }

    // MARK: Attention actions

    /// Brings a held-back app forward (pill Go or the shortcut).
    func go(_ key: AppKey? = nil) {
        let item = key == nil ? queue.first : queue.items.first { $0.key == key }
        guard let item, let app = NSRunningApplication(processIdentifier: item.pid), !app.isTerminated else {
            if let k = key ?? queue.first?.key { queue.remove(k) }
            return
        }
        cancelRestore()
        queue.remove(item.key)
        suspended[item.key] = nil
        goAllowance[item.pid] = InputMonitor.now()
        if app.isHidden { app.unhide() }
        if !app.activate(options: [.activateAllWindows]) {
            if let url = app.bundleURL {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                config.addsToRecentItems = false
                NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
            }
        }
    }

    func dismiss(_ key: AppKey) { queue.remove(key) }
    func dismissAll() { queue.removeAll() }

    func setRule(_ rule: Rule, for key: AppKey, name: String) {
        let path = NSWorkspace.shared.runningApplications.first { Engine.key(of: $0) == key }?.bundleURL?.path
        store.setRule(rule, for: key, name: name, path: path)
        if rule == .allow { queue.remove(key); flaps.forget(key) }
    }

    func setFlapLimit(_ n: Int) {
        store.settings.flapLimit = n
        flaps.limit = n
    }

    #if SNAPSHOT
    func loadDemoQueue(_ items: [(AppKey, String, Int, BlockReason, Bool)]) {
        for (k, n, tries, r, f) in items.reversed() {
            for _ in 0..<tries { queue.add(key: k, name: n, pid: 0, reason: r, at: Date(), flapping: f) }
        }
        attentionTick += 1
    }
    #endif
}

// FocusLab: runs Thief and Victim (and optionally Keepfront) and measures what happens.
// It types synthetic "a" keys into Victim, lets Thief steal focus, and reports how many steals landed,
// how many keystrokes reached the wrong app and how fast Keepfront put Victim back.
//
//   build/focuslab <mode> [--level low|medium|high|off] [--keepfront] [--idle] [--open-loop] [--go] [--out DIR]
//
// Modes are Thief's: activate (modern cooperative call), legacy (activate ignoringOtherApps), front, windowless.
// Safety: keys are only posted while Victim or Thief is in front; anything else in front pauses typing.
// This takes over the screen for ~20 s per run. Only run it when the Mac is free.

import AppKit
import CoreGraphics

let args = CommandLine.arguments
func flag(_ n: String) -> Bool { args.contains(n) }
func arg(_ n: String, _ d: String) -> String {
    if let i = args.firstIndex(of: n), i + 1 < args.count { return args[i + 1] }
    return d
}
let mode = args.count > 1 && !args[1].hasPrefix("--") ? args[1] : "activate"
let level = arg("--level", "medium")
let useKeepfront = flag("--keepfront")
let idle = flag("--idle")
let openLoop = flag("--open-loop")
let testGo = flag("--go")
let steals = Int(arg("--count", "4")) ?? 4
let every = Double(arg("--every", "3")) ?? 3
let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent() // build/
let out = URL(fileURLWithPath: arg("--out", NSTemporaryDirectory() + "focuslab-\(mode)-\(Int(Date().timeIntervalSince1970))"))
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func now() -> Double { ProcessInfo.processInfo.systemUptime }
let t0 = now()

final class Box: @unchecked Sendable { var timeline: [(Double, String, Int32)] = [] }
let box = Box()
NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
    if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
        box.timeline.append((now() - t0, app.bundleIdentifier ?? "?", app.processIdentifier))
    }
}

func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

func launch(_ name: String, args: [String] = [], env: [String: String] = [:], activate: Bool) -> NSRunningApplication? {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = activate
    config.arguments = args
    config.environment = env
    config.createsNewApplicationInstance = true
    nonisolated(unsafe) var result: NSRunningApplication?
    nonisolated(unsafe) var done = false
    NSWorkspace.shared.openApplication(at: root.appendingPathComponent(name), configuration: config) { app, err in
        result = app; done = true
        if let err { print("launch \(name) failed: \(err)") }
    }
    let deadline = now() + 10
    while !done && now() < deadline { pump(0.05) }
    return result
}

let labEnv = ["KF_LAB_DIR": out.path]
var keepfront: NSRunningApplication?
if useKeepfront {
    let data = out.appendingPathComponent("kf", isDirectory: true)
    try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    let settings = "{\"level\":\"\(level)\",\"onboarded\":true,\"autoCheckUpdates\":false}"
    try? settings.write(to: data.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
    keepfront = launch("Keepfront.app", env: ["KEEPFRONT_DATA_DIR": data.path], activate: false)
    pump(1.5)
}

guard let victim = launch("Victim.app", env: labEnv, activate: true) else { print("no victim"); exit(1) }
pump(1.0)
let thiefArgs = ["--mode", mode, "--every", String(every), "--count", openLoop ? "0" : String(steals)]
guard let thief = launch("Thief.app", args: thiefArgs, env: labEnv, activate: false) else { print("no thief"); exit(1) }
pump(0.3)
_ = victim.activate(options: [])
pump(0.5)

let ownBundles: Set<String> = ["io.github.runtuck.keepfront.test.victim", "io.github.runtuck.keepfront.test.thief"]
let src = CGEventSource(stateID: .hidSystemState)
var posted = 0, skipped = 0
func typeKey() {
    guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, ownBundles.contains(front) else { skipped += 1; return }
    let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)  // "a"
    let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
    down?.post(tap: .cghidEventTap)
    up?.post(tap: .cghidEventTap)
    posted += 1
    // If something else came to the front in between (a password prompt, say), stop the run right away.
    if let after = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, !ownBundles.contains(after),
       after != "io.github.runtuck.keepfront" {
        print("Stopped: \(after) came to the front.")
        aborted = true
    }
}
var aborted = false

let duration = every * Double(steals) + 1.5
let end = now() + duration
var nextOpen = now() + every
var goDone = false
while now() < end {
    if aborted { break }
    if !idle { typeKey() }
    if openLoop && now() >= nextOpen {
        nextOpen += every
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", root.appendingPathComponent("Thief.app").path]
        try? p.run()
    }
    if testGo && useKeepfront && !goDone && now() > end - 1.2,
       let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, ownBundles.contains(front) {
        goDone = true
        // ⌃⌥Space: Keepfront's Go shortcut.
        for (code, down) in [(UInt16(59), true), (58, true), (49, true), (49, false), (58, false), (59, false)] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = down || code == 49 ? [.maskControl, .maskAlternate] : []
            e?.post(tap: .cghidEventTap)
        }
        pump(0.6)
    }
    pump(idle ? 0.05 : 0.085)
}
pump(0.8)
let finalFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"

// Was the pill on screen at some point? (Keepfront window at status-bar level.)
func read(_ role: String) -> [String: Any] {
    guard let d = try? Data(contentsOf: out.appendingPathComponent("\(role).json")),
          let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
    return j
}
let v = read("victim"), t = read("thief")
thief.terminate(); victim.terminate(); keepfront?.terminate()
pump(0.5)

let thiefID = "io.github.runtuck.keepfront.test.thief", victimID = "io.github.runtuck.keepfront.test.victim"
var landed = 0
var restores: [Double] = []
for (i, e) in box.timeline.enumerated() where e.1 == thiefID {
    landed += 1
    if let back = box.timeline[(i + 1)...].first(where: { $0.1 == victimID }) { restores.append(back.0 - e.0) }
}
var historyBlocked = 0
if useKeepfront, let d = try? Data(contentsOf: out.appendingPathComponent("kf/history.json")),
   let list = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
    historyBlocked = list.filter { ($0["blocked"] as? Bool) == true }.count
}
let restoreMs = restores.map { Int($0 * 1000) }
let summary: [String: Any] = [
    "mode": mode, "level": useKeepfront ? level : "none", "idle": idle, "openLoop": openLoop,
    "stealAttempts": openLoop ? steals : (t["steals"] as? Int ?? 0),
    "thiefActivations": landed, "keysPosted": posted, "keysSkipped": skipped,
    "keysToVictim": v["keys"] as? Int ?? -1, "keysToThief": t["keys"] as? Int ?? -1,
    "restoreMs": restoreMs, "finalFront": finalFront, "keepfrontBlocked": historyBlocked,
    "timeline": box.timeline.map { String(format: "%.3f %@", $0.0, $0.1) },
]
let json = try! JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
try? json.write(to: out.appendingPathComponent("summary.json"))
print(String(decoding: json, as: UTF8.self))
exit(0)

// Keepfront's files: settings, rules and history as JSON in ~/Library/Application Support/Keepfront.
// Written atomically, readable only by you (0600). Keystrokes are never recorded, only when apps tried to come forward.

import AppKit
import Observation

@MainActor @Observable
final class Store {
    var settings: SettingsData { didSet { if settings != oldValue { save(.settings) } } }
    private(set) var rules: [RuleEntry] = []
    private(set) var history: [HistoryEntry] = []
    /// Set when a file couldn't be read or written, shown in Settings.
    var fileError: String?

    @ObservationIgnored let folder: URL
    @ObservationIgnored private var historyDirty = false
    @ObservationIgnored private var historyTimer: Timer?

    enum File: String { case settings = "settings.json", rules = "rules.json", history = "history.json" }

    init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Keepfront", isDirectory: true)
        self.folder = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
        settings = SettingsData()
        if let data = read(.settings) {
            if let s = try? Store.decoder.decode(SettingsData.self, from: data) {
                settings = s
            } else {
                // Keep the unreadable file next to the new one instead of overwriting it.
                let bad = self.folder.appendingPathComponent("settings.json.bad")
                try? FileManager.default.removeItem(at: bad)
                try? FileManager.default.moveItem(at: url(.settings), to: bad)
                fileError = "Settings were unreadable and were reset. The old file is settings.json.bad."
            }
        }
        if let data = read(.rules) { rules = RulesFile.decode(data) }
        if let data = read(.history) { history = HistoryMath.pruned(HistoryFile.decode(data), now: Date()) }
    }

    /// KEEPFRONT_DATA_DIR is for test runs only: it's honoured only inside the temporary folder.
    static func testFolder(from env: String?) -> URL? {
        guard let env, env.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: env, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        return url.path.hasPrefix(tmp.path + "/") ? url : nil
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private func url(_ file: File) -> URL { folder.appendingPathComponent(file.rawValue) }

    private func read(_ file: File) -> Data? {
        let u = url(file)
        // Refuse links and anything that isn't a plain, reasonably sized file.
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: u.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.size] as? Int ?? 0) < 60_000_000 else { return nil }
        return try? Data(contentsOf: u)
    }

    private func write(_ data: Data, to file: File) {
        do {
            try data.write(to: url(file), options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(file).path)
            fileError = nil
        } catch {
            fileError = "Couldn’t save \(file.rawValue): \(error.localizedDescription)"
        }
    }

    private func save(_ file: File) {
        #if SNAPSHOT
        return
        #else
        switch file {
        case .settings: if let d = try? Store.encoder.encode(settings) { write(d, to: .settings) }
        case .rules: if let d = try? Store.encoder.encode(rules) { write(d, to: .rules) }
        case .history: if let d = try? HistoryFile.encode(history) { write(d, to: .history) }
        }
        #endif
    }

    // MARK: Rules

    func rule(for key: AppKey) -> Rule { rules.first { $0.app == key }?.rule ?? .follow }

    var ruleMap: [AppKey: Rule] { Dictionary(rules.map { ($0.app, $0.rule) }, uniquingKeysWith: { a, _ in a }) }

    func setRule(_ rule: Rule, for key: AppKey, name: String, path: String?) {
        if let i = rules.firstIndex(where: { $0.app == key }) {
            rules[i].rule = rule
            rules[i].name = name
            if let path { rules[i].path = path }
        } else {
            rules.append(RuleEntry(app: key, name: name, path: path, rule: rule))
        }
        rules.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        save(.rules)
    }

    func removeRule(_ key: AppKey) {
        rules.removeAll { $0.app == key }
        save(.rules)
    }

    // MARK: History

    func record(_ entry: HistoryEntry) {
        history.append(entry)
        if history.count > HistoryMath.maxEntries + 500 { history = HistoryMath.pruned(history, now: Date()) }
        historyDirty = true
        // Batch writes: at most one every 20 seconds.
        if historyTimer == nil {
            historyTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushHistory() }
            }
            historyTimer?.tolerance = 5
        }
    }

    func flushHistory() {
        historyTimer?.invalidate()
        historyTimer = nil
        guard historyDirty else { return }
        historyDirty = false
        history = HistoryMath.pruned(history, now: Date())
        save(.history)
    }

    func clearHistory() {
        history.removeAll()
        historyDirty = true
        flushHistory()
    }

    #if SNAPSHOT
    func loadDemo(history: [HistoryEntry], rules: [RuleEntry]) {
        self.history = history
        self.rules = rules
    }
    #endif
}

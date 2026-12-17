// How Keepfront's own windows behave with Spaces and full-screen apps, kept in one place so it can be tested.
//
// The rule: nothing Keepfront shows (Settings, the pill, update prompts, the first-run window) ever appears over
// another app's full-screen Space. No window joins every Space or acts as a full-screen auxiliary, and none sits
// above the normal window level except the pill, which is only ever shown on a desktop Space.

import AppKit

@MainActor
enum WindowRules {
    /// The pill: on the Space it was shown on only, out of ⌘-` cycling, never a full-screen window itself.
    static let pillBehavior: NSWindow.CollectionBehavior = [.transient, .ignoresCycle, .fullScreenNone]
    static let pillLevel: NSWindow.Level = .statusBar

    /// Settings (also the first-run window and where updates are offered): an ordinary managed window.
    static let settingsBehavior: NSWindow.CollectionBehavior = [.managed, .participatesInCycle, .fullScreenNone]
    static let settingsLevel: NSWindow.Level = .normal

    /// Flags that would put a window over, or onto, another app's full-screen Space.
    static let forbidden: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .moveToActiveSpace]

    static func configurePill(_ panel: NSPanel) {
        panel.level = pillLevel
        panel.collectionBehavior = pillBehavior
    }

    static func configureSettings(_ window: NSWindow) {
        window.level = settingsLevel
        window.collectionBehavior = settingsBehavior
    }
}

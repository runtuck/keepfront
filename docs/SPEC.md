# Keepfront spec (1.0)

Keepfront stops apps from stealing keyboard focus, restores you to the app you were in, and tells you who tried.

- macOS 14+, universal. Swift 6, AppKit menu bar app (LSUIElement) with SwiftUI Settings and History. Bundle id `io.github.runtuck.keepfront`.
- Local only, no accounts, no telemetry. The only network call is the optional update check against GitHub Releases for `runtuck/keepfront`.
- No permissions. Never records key contents, only timing.

## Features

1. **Protection levels.** Off; Low = block only while typing (keystroke within the last 1.5 s, configurable 0.5 to 5 s); Medium (default) = Low + launch rule (an app you launched may come forward on its own only if you haven't typed or clicked in another app since launching it, otherwise it waits in the pill); High = nothing comes forward unless you click it, ⌘-Tab, the Dock, a launcher, a link you just clicked, or the Keepfront shortcut.
2. **Keystrokes never go to the wrong app** mid-typing. System auth prompts (SecurityAgent, coreautha, loginwindow, LocalAuthentication) are always allowed.
3. **Per-app rules:** Always allow / Follow level / Never (only via click, ⌘-Tab, the shortcut). Built-in allows for launchers, auth agents, system UI and Keepfront.
4. **Attention pill:** non-activating panel near the top of the active screen, "*App* wanted your attention", Go (⌃⌥Space, Carbon `RegisterEventHotKey`), Always Allow, dismiss; fades after ~6 s and leaves a dot on the menu bar icon; queues multiple apps; optional silent mode.
5. **Invisible-focus guard:** an app that takes focus with no visible on-screen window (CGWindowList, no titles) is treated as a steal even outside the typing window.
6. **Flapping guard:** restores are rate-limited; an app that tries more than N times a minute collapses to one pill entry and Never is suggested.
7. **History:** blocked and allowed switches with app, time, reason; counts today / 7 days; top offenders; CSV export; 30-day retention; Clear.
8. **Menu bar:** state icon (on / paused / off), "N blocked today", level picker, pause 15 min / 1 h / until tomorrow, recent offenders, Settings, Check for Updates.
9. **Accessibility:** VoiceOver labels, the pill posts an announcement, keyboard operable, Reduce Motion / Increase Contrast.
10. **Updates:** automatic daily check option, Check Now / Update (GitHub Releases API, signed zips).
11. **Launch at login** via `SMAppService`.

## How it works

- Observe `NSWorkspace.didActivateApplicationNotification`, tracking the previous front app.
- Intent from `CGEventSource.secondsSinceLastEventType` (key down, mouse down, gestures), `CGEventSource.flagsState` sampled quickly only while the keyboard is in use (⌘/⌃/⌥ held means ⌘-Tab or a shortcut), a global mouse-down monitor plus the window list to see what a click landed on, launchers as the previous app, and recent launches.
- Restore: activate the previous app on behalf of the app that jumped in, verify after a few ms; then a plain activate; then hide the app that jumped in; then ask LaunchServices to open the previous app. If all fail, fall back to notify-only and say so in the UI.
- Storage: JSON in `~/Library/Application Support/Keepfront` (0600).

## Non-goals

Always-on-top, focus changes inside one app, stopping Dock bounces or notifications, Space control, an iPhone side.

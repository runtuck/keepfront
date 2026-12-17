# Changelog

## 1.0.0

First public release.

- Stops apps from stealing keyboard focus and puts you back in the app you were using, so keystrokes don't land in the wrong window.
- Protection levels: Off, Low (not while typing), Medium (Low plus the launch rule, the default) and High (only what you ask for).
- Always lets through clicks, ⌘-Tab and shortcuts, the Dock, launchers (Spotlight, Raycast, Alfred, LaunchBar), links you click, and password, Touch ID and permission prompts.
- Invisible-focus guard: an app that takes focus without any visible window counts as a steal.
- Attention pill: "App wanted your attention" with Go (⌃⌥Space), Always Allow and dismiss. It never takes focus, fades after 6 seconds, leaves a dot on the menu bar icon and queues several apps. Optional silent mode.
- Flapping guard: an app that keeps trying collapses to one entry and Keepfront suggests Never.
- Per-app rules: Always allow, Follow level, Never.
- History: blocked and allowed switches with app, time and reason, counts for today and 7 days, top offenders, CSV export, 30-day retention, Clear.
- Menu bar: state icon, blocked today, level, pause (15 minutes, 1 hour, until tomorrow morning), recent offenders.
- No permissions needed. Nothing leaves your Mac except the optional daily update check against GitHub Releases, with signed one-click updates.
- VoiceOver labels and announcements, keyboard operable, Reduce Motion and Increase Contrast support, light and dark mode.
- Open at login.

# Changelog

## 1.0.4

- Fixed: after using a menu bar or overlay tool (a screenshot tool like CleanShot X, a notch panel, dictation), the keys you pressed in it (Return, Escape, a file name) counted as typing, so the app you were in was held back when the tool handed you back to it, and you had to click it. Landing back on the app you were in before such a tool is now always allowed.
- Fixed: after unlocking the Mac or answering a password or Touch ID prompt, the app you landed on could be held back because the password counted as typing. Keepfront no longer counts keys typed into the login window or system password prompts.

## 1.0.3

- Settings always says what the last update check found: "Up to date", "Version x.y.z is available" or that it didn't finish, with when it ran. Before, after a relaunch it only said "Last checked 4 hours ago".
- Opening Settings re-checks when the last answer is over an hour old (only if automatic checks are on). It updates the row in place and never opens a window.
- The Check Now, Update and Release Notes buttons and the pill's dismiss button have clearer VoiceOver labels and hints.
- README: the checksum example no longer names an old version.

## 1.0.2

- Settings now opens with a clear status line: "You're protected · Medium" on a fresh install (nothing to set up), or that protection is paused or off.
- The pill no longer joins every Space. It stays on the desktop it appeared on, so it can't follow you onto a full-screen app's Space. All of Keepfront's window rules now live in one place and are checked by tests.
- On first launch, if you're in a full-screen app, the welcome window waits until you leave it instead of pulling you out.
- The weekly chart uses plain bars in Keepfront's accent color.
- The CI test build no longer times out type-checking one long expression on GitHub's older Swift compiler.

## 1.0.1

- Fixed: switching apps yourself right after typing could be bounced back with "You were typing". Keepfront now only holds an app back when a keystroke is clearly your latest input: a click, scroll, trackpad gesture, modifier press or Space change after it means you moved on, and it lets the app through. Swiping between desktops and full-screen apps, Mission Control, and an app's own quick-entry panel (type into it, then its window opens) are now recognized as you. When unsure, Keepfront allows.
- The no-visible-window guard now applies only while you type (and always at High), so apps arriving from another Space aren't held back.
- Release check workflow: the checksum check now runs on Linux, so it no longer fails when GitHub has no macOS runner free (1.0.0's check was cancelled after 15 minutes in the queue without ever starting). Tests still run on macOS.
- Nothing of Keepfront's appears over a full-screen app any more. The pill is skipped while the app in front is full screen (the menu bar dot and History still record it), and Settings, History and the first-run window open on a normal desktop instead of floating over a full-screen Space.
- Updating is one click from the menu bar: **Update to x.y.z and Relaunch** installs the new version and reopens Keepfront, and **What's New** opens the release notes.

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

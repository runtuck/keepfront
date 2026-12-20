# Keepfront

**Stop apps from stealing your keyboard focus.** You're halfway through a password, a message or a line of code, and some app jumps in front. Your next keystrokes land in the wrong window. Keepfront stops that: it notices the jump, puts you straight back where you were, and quietly tells you who tried.

Free, open source, no account, no permissions to grant, nothing leaves your Mac.

![Keepfront's pill: "Huddle wanted your attention", with Always Allow, Go and dismiss](docs/screenshot-pill.png)

## Download

Get the latest `Keepfront-x.y.z.zip` from [Releases](https://github.com/runtuck/keepfront/releases). It is a universal app for Apple silicon and Intel Macs and needs **macOS 14 Sonoma or later**.

To check the download, compare its checksum with the `.sha256` file on the release page (use the version you downloaded):

```sh
shasum -a 256 ~/Downloads/Keepfront-*.zip
```

## Install

1. Unzip it and drag **Keepfront.app** into your **Applications** folder.
2. Open it. The first time, macOS says it "can't be verified". That is expected: Keepfront is free and is not notarized by Apple. Click **Done**.
3. Open **System Settings > Privacy & Security**, scroll down to the message about Keepfront, and click **Open Anyway**. Confirm with your password or Touch ID, then click **Open**.

You only do this once per download. Prefer Terminal? This removes the download quarantine flag instead:

```sh
xattr -dr com.apple.quarantine /Applications/Keepfront.app
```

## Permissions

None. Keepfront does **not** ask for Accessibility, Input Monitoring, Screen Recording or Full Disk Access. It only needs to know *when* you last typed or clicked, which macOS shares with any app, and which app is in front.

## How it decides

When an app comes to the front, Keepfront asks: did you ask for this?

**Always yes:** you clicked the app, its Dock icon or a notification; you pressed ⌘-Tab or another shortcut; you opened it from Spotlight, Raycast, Alfred or LaunchBar; you clicked a link that opened it; you pressed Keepfront's Go shortcut. Password, Touch ID and permission prompts always come through, whatever your settings.

Then your **protection level** decides the rest:

| Level | What it does |
| --- | --- |
| **Off** | Nothing. Apps come forward whenever they like. |
| **Low** | Apps can't jump in while you're typing (a keystroke in the last 1.5 seconds; you can set 0.5 to 5). |
| **Medium** (default) | Low, plus the launch rule: an app you launched may come forward on its own only if you haven't typed or clicked in another app since. Otherwise it waits for you. |
| **High** | Nothing comes forward unless you asked for it in one of the ways above. |

An app that grabs focus **without showing any window** while you type is treated as a steal (some background helpers do this, and your typing vanishes into nowhere); at High it always is.

Keepfront fails open: it only holds an app back when a keystroke is clearly your latest input. A click, scroll, trackpad swipe, modifier press or Space change after your last key means you moved on, so whatever comes forward next is let through.

When Keepfront holds an app back, it puts you back in the app you were using within a few milliseconds, so your keystrokes keep going to the right place.

## The pill

A small pill near the top of the screen says **"*App* wanted your attention"**:

- **Go** (or **⌃⌥Space** from anywhere) switches to it.
- **Always Allow** lets that app come forward whenever it likes from now on.
- **×** dismisses it.

The pill never takes focus itself. It fades after about 6 seconds and leaves a dot on the menu bar icon; the menu lists everything that's waiting. Several apps queue up in one pill. While you're in a full-screen app the pill stays away entirely: you get the dot and the History entry instead. Prefer quiet? Switch off **Show the pill** in Settings and you get just the dot.

An app that keeps trying (more than 5 times a minute, adjustable) collapses into one entry: "*App* keeps trying", with **Never** suggested.

![Settings, History tab: blocks today and this week, top offenders and the list of blocked switches](docs/screenshot-history.png)

## Per-app rules

In **Settings > Apps**, give any app a rule:

- **Always allow**: it comes forward whenever it likes.
- **Follow level**: it obeys your protection level (the default).
- **Never**: it only comes forward when you click it, ⌘-Tab to it or press ⌃⌥Space.

Add apps from the running apps list, from any app on disk, or with **Always Allow** in the pill. Launchers and system prompts are always allowed and can't be blocked.

## "Who stole my focus?"

**Settings > History** shows blocks today and over 7 days, the top offenders (change their rule right there), and every switch Keepfront saw: which app, when, over which app and why it was allowed or blocked. Export it as CSV or clear it. History is kept for 30 days, on this Mac only.

## The menu bar

Click the Keepfront icon for: whether it's on, paused or off; **N blocked today**; apps waiting for you; the protection level; **Pause** for 15 minutes, 1 hour or until tomorrow morning; recent offenders with their rules; History, Settings and Check for Updates.

The icon is two stacked windows: solid front window when Keepfront is on, a pause sign when paused, hollow when off, and a dot when something is waiting.

## Updates

Keepfront checks GitHub for a newer release once a day. When one is out, the menu bar menu shows **Update to x.y.z and Relaunch**: one click and it installs and reopens. **Settings > Updates** shows your version, **Check Now**, and **Update** when one is out. Updating downloads the release zip from GitHub and only installs it if it matches the release's SHA-256 checksum **and** that checksum carries the maintainer's Ed25519 signature (the public key is built into Keepfront), so a file swapped on GitHub by someone else is refused. It then checks the bundle id, version and code signature, swaps the new app in and reopens. If any check fails nothing is changed. Switch off **Check for updates automatically** to stop the daily check.

## Accessibility

Every control has a VoiceOver label, the pill announces itself ("*App* wanted your attention. Press Control Option Space to go to it."), everything in the menu and Settings works from the keyboard, and the pill respects Reduce Motion (no fades) and Increase Contrast (stronger outline).

## Uninstall

1. Quit Keepfront from its menu.
2. If you turned on **Open at login**, turn it off first (or remove Keepfront in **System Settings > General > Login Items**).
3. Drag Keepfront.app from Applications to the Trash.
4. Optional: delete its settings, rules and history:

```sh
rm -r ~/Library/Application\ Support/Keepfront
```

## Privacy

- **The update check is the only network access.** Once a day, starting a few minutes after you first open Keepfront (or when you click **Check Now**), Keepfront asks `api.github.com` for the latest release of `runtuck/keepfront`. No cookies, no identifiers, nothing about you or your Mac is sent beyond the request itself. Updates are only downloaded when you click **Update**.
- No account, no analytics, no telemetry.
- **Keepfront never records what you type.** It reads only the time since your last keystroke or click and whether ⌘, ⌃ or ⌥ is held, never which keys. It reads the list of on-screen windows (owner, position, size) without window titles, so it never needs Screen Recording.
- It saves three files in `~/Library/Application Support/Keepfront`, readable only by you: `settings.json`, `rules.json` (your per-app rules) and `history.json` (app, time, reason, at most 30 days).
- Built with the hardened runtime.

## Limitations

- **Starting something from the keyboard.** If you press Return in Terminal to run `open -a Safari`, or use an app's own keyboard command that opens another app, Keepfront sees fresh typing and may hold the new app back. It waits in the pill: press ⌃⌥Space. (Telling those keystrokes apart would need Input Monitoring, which Keepfront deliberately doesn't ask for.) Giving that app **Always allow** also works.
- Keepfront watches which **app** is in front, not windows or tabs inside one app, so it can't stop an app from moving focus between its own windows.
- It doesn't stop Dock bouncing, notifications, sounds or always-on-top windows, and doesn't control Spaces.
- If macOS ever refuses every way of switching you back (Keepfront tries four), Keepfront says so in the pill and the menu and falls back to telling you who tried.
- Keepfront stops careless apps, not malicious ones. Without special permissions it can't verify much about an app beyond its name and location, so an app written to dodge it (timing its jumps to your clicks or shortcuts, or pretending to be a launcher) could slip through.
- Keepfront itself must be running: protection starts when it opens (turn on **Open at login**).

## Build from source

You need Xcode 16 or later (or its Command Line Tools). From the repository root:

```sh
./build.sh            # build for this Mac: build/Keepfront.app
./build.sh test       # run the unit tests
./build.sh release    # universal build: dist/Keepfront-<version>.zip, .sha256 and .sig
./build.sh snapshot   # render the real views with demo data to docs/snapshots (offscreen)
./build.sh thief      # build the Thief and Victim test apps and FocusLab (see Tools/README.md)
```

The app is a small Swift 6 program with no dependencies:

- `Source/Logic.swift`: the focus policy, rules, flapping guard, history math, CSV, versions and release checks (unit tested in `Tests/main.swift`)
- `Source/Engine.swift`: watches the front app, applies the policy, switches you back
- `Source/Input.swift`: input timing, click targets and the window list (no permissions)
- `Source/Pill.swift`, `Source/Settings.swift`, `Source/main.swift`: the pill, Settings and the menu bar
- `Source/Store.swift`: the JSON files
- `Source/Updater.swift`: the update check and in-place update

Releases are built on the maintainer's Mac with `./build.sh release` (ad-hoc signed with the hardened runtime, plus an update signature made by `Tools/sign_release.swift`) and uploaded by hand. The GitHub workflow (`.github/workflows/release.yml`) only runs the tests and checks the published zip against its checksum; it never uploads anything.

## License

MIT. See [LICENSE](LICENSE).

Keepfront is an independent project and is not affiliated with or endorsed by Apple. macOS and Mac are trademarks of Apple Inc.

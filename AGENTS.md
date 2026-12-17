# AGENTS.md

Notes for AI coding agents (and humans) working on Keepfront. Start with `README.md` and `docs/SPEC.md`.

- Stack: Swift 6 + AppKit/SwiftUI, macOS 14+, no Xcode project and no dependencies. `./build.sh` (build), `./build.sh test`, `./build.sh release`, `./build.sh snapshot`, `./build.sh thief`.
- Keep every decision in the pure `Policy.decide` (`Source/Logic.swift`) and test it in `Tests/main.swift`. The engine only gathers facts and acts.
- No permissions: never add Accessibility, Input Monitoring, Screen Recording or Apple Events. Never read key codes or window titles. Only timing.
- The update check in `Source/Updater.swift` is the only network code.
- The pill must never take focus (non-activating panel that can't become key).
- Release zips are signed (Ed25519) by `Tools/sign_release.swift`; the private key lives outside the repo at `~/.config/runtuck/keepfront-signing.key`. Never commit it. The public key is `ReleaseCheck.publicKey`.
- `-D SNAPSHOT` builds render the real views with demo data (`Source/Snapshot.swift`). Never ship them.
- `Tools/Thief` (Thief, Victim, FocusLab) takes over the screen and types synthetic keys into its own Victim window. Only run it when nobody is using the Mac.
- Version lives in `build.sh` (`VERSION`, `BUILD`) and `CHANGELOG.md`.

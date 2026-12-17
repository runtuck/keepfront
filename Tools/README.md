# Test tools

**These take over the screen.** Only run them when nobody is using the Mac.

`./build.sh thief` builds three things in `build/`:

- **Victim.app**: a window with a text box that counts the keystrokes it receives.
- **Thief.app**: steals focus on a timer, the way real apps do: `--mode activate` (the modern call), `legacy` (`activate(ignoringOtherApps:)`), `front` (also orders its window front) or `windowless` (takes focus with no window). `--every 3 --count 4` sets the timing.
- **focuslab**: starts Victim, then Thief, types synthetic `a` keys into Victim about 12 times a second, and reports how many steals landed, how many keystrokes reached Thief and how fast focus came back. It only types while Victim or Thief is in front; anything else in front pauses typing.

Both test apps write only counts (never characters) to `$KF_LAB_DIR`. FocusLab stops the run if any other app comes to the front.

Posting synthetic keys needs Accessibility for the terminal that runs `focuslab` (and so for everything else run from that terminal). Turn it off again afterwards if you granted it just for this. If FocusLab is killed mid-run, quit Thief and Victim yourself.

```sh
./build.sh build && ./build.sh thief
build/focuslab legacy                                # no Keepfront: the baseline
build/focuslab legacy --keepfront --level medium     # with Keepfront (uses a throwaway data folder)
build/focuslab windowless --keepfront --idle         # invisible-focus guard while you're not typing
build/focuslab activate --keepfront --open-loop      # `open -a Thief` every 3 s while typing
build/focuslab legacy --keepfront --level high --idle --go   # High, then press ⌃⌥Space to go
```

Each run prints a JSON summary (also saved as `summary.json` in its output folder).

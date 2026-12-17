<p align="center"><img src="docs/icon.png" width="128" alt="Caffeinate icon"></p>

# Caffeinate

A small native macOS menu bar app that keeps your Mac awake. Click once to turn it on, click again to turn it off.

It holds the same IOKit power assertion that `/usr/bin/caffeinate` uses, so it doesn't need to start a child process. It is written in AppKit only (no SwiftUI) and has no polling timers. It uses about **14 MB** of memory, and the universal app binary is about **200 KB**.

## Features

- **One-click toggle.** Left-click the cup in the menu bar. The cup is filled while it's on.
- **Timed sessions.** Keep the Mac awake for 15 min to 8 h, or a custom duration (`45m`, `1h30m`, `2.5h`, or a plain number of minutes).
- **Turn off at a time of day.** Pick a time; a time that has already passed today means tomorrow.
- **Low-battery cutoff.** It turns itself off when the battery drops below a level you choose (5–50%, **default 15%**). This only applies on battery power. If the battery is already below the limit, it won't turn on.
- **Keep Display Awake.** Optional. When it's off, the system stays awake but the display can sleep (`caffeinate -i`); when it's on, the display stays awake too (`caffeinate -d`).
- **Launch at Login.**
- **Timers survive sleep.** Deadlines use the wall clock, so a timer still ends on time even if the Mac sleeps in between.

## Usage

| Action | Result |
| --- | --- |
| Left-click | Turn on (until you turn it off) or turn off |
| Right-click, or ⌃/⌥-click | Open the menu: timers, battery limit, display, login, quit |

The menu shows the current state, when the session ends, how much time is left, and why it last turned off (timer ended or low battery).

## Build and install

Needs the Xcode command line tools and macOS 14 or later.

```sh
./build.sh           # → build/Caffeinate.app (universal, ad-hoc signed)
./build.sh install   # also copies it to /Applications and launches it
```

The app icon is generated in code by `scripts/make-icon.swift`, which writes `Resources/AppIcon.icns`. To change the icon, delete that file and build again.

## How it works

| File | Role |
| --- | --- |
| `Sources/PowerAssertion.swift` | Creates and releases the `IOPMAssertion` (`PreventUserIdleSystemSleep` / `PreventUserIdleDisplaySleep`) |
| `Sources/BatteryMonitor.swift` | Battery level from `IOPowerSources`. macOS notifies it of changes, so there is no polling, and it only listens while the app is on |
| `Sources/AppDelegate.swift` | Status item, menu (built only when opened), wall-clock `DispatchSourceTimer` for scheduled turn-off, and settings in `UserDefaults` |
| `Sources/main.swift` | Starts the app as a menu-bar-only app with no Dock icon |

While it's on, you can check the assertion with:

```sh
pmset -g assertions | grep "Caffeinate menu bar app"
```

## License

[MIT](LICENSE) © Carpe Diem Creations

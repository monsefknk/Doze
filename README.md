# Doze — why won't my Mac sleep?

[![CI](https://github.com/monsefknk/Doze/actions/workflows/ci.yml/badge.svg)](https://github.com/monsefknk/Doze/actions/workflows/ci.yml)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![macOS 14](https://img.shields.io/badge/macOS-14%2B-000?logo=apple)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

A tiny menu bar app that answers two questions macOS hides behind `pmset`:

1. **Right now:** which app is keeping my Mac awake, and why?
2. **Last night:** how much battery did my MacBook lose asleep in my bag, and what kept waking it?

The menu bar shows a moon when your Mac can sleep and a coffee cup when something is holding it awake.

| Something is keeping it awake | All clear, with recent sleep |
|---|---|
| ![](screenshots/busy-light.png) | ![](screenshots/calm-light.png) |
| ![](screenshots/busy-dark.png) | ![](screenshots/calm-dark.png) |

<!-- A short GIF of the menu opening goes here: screenshots/demo.gif -->

## Features

- **Plain-English sleep blockers.** "Safari is keeping your screen on · A video is playing · 47 min"
  instead of `pid 412(Safari): PreventUserIdleDisplaySleep named: "Playing video"`.
- **Owner, not middleman.** When a daemon such as `coreaudiod` holds the Mac awake *for* an app,
  Doze names the app. Helper processes that report a bundle ID are shown as the app they belong to.
- **Lid-closed warnings.** Apps that can keep the Mac awake even with the lid shut (on power) are
  flagged in orange.
- **Noise filtered out.** macOS's own bookkeeping ("you moved the mouse", "the display is on") is
  hidden, and short background tasks (push notifications, backups) are listed separately.
- **Quit the culprit** with one click, for regular apps.
- **Recent sleep.** Each sleep longer than 15 minutes, with the battery it cost, how many times the
  Mac woke in the dark, and the most common reason: scheduled background work, Wi-Fi traffic, Power
  Nap maintenance, a charger being connected…
- **Copy Report** puts a text summary on the clipboard, ready for a forum post or a bug report.
- Open at login, no Dock icon, nearly zero CPU: assertions are read every 60 s while the menu is
  closed and every 5 s while it's open.

## Install

**Download:** grab `Doze.zip` from the [latest release](https://github.com/monsefknk/Doze/releases/latest),
unzip it and move **Doze.app** to Applications. The app isn't notarized yet, so the first time macOS
will block it: open **System Settings → Privacy & Security** and click **Open Anyway** (see Known limitations).

**Homebrew:** a cask is on the roadmap.

## Usage

Click the moon (or cup) in the menu bar. That's it.

From a terminal, the same report prints without opening the menu:

```bash
/Applications/Doze.app/Contents/MacOS/Doze -report
```

```
3 apps are keeping your Mac awake.
• AlDente can keep your Mac awake even with the lid closed (on power) (for 13 min) — “AlDente-Pro”
• Caffeinated is keeping your screen on (for 7 min) — “Sleep mode disabled by user”
• Claude is keeping your Mac awake (for 9 min) — “Electron”

Recent sleep:
• Tue 22:33: 12 h · lost 2% · 51 dark wakes (Scheduled background work ×36, Maintenance (Power Nap, network upkeep) ×9)
```

## How it works

- **Who's awake:** `IOPMCopyAssertionsByProcess` (public IOKit) lists every power assertion by
  process. Doze uses each assertion's *true* type, so legacy names like `NoIdleSleepAssertion` map to
  what they actually do. It then groups assertions by owning app, keeps the most disruptive effect and
  the earliest start, and turns the assertion names into hints ("WebRTC…" → a call is in progress).
- **What woke it:** Doze reads `pmset -g log` (no admin rights needed) in the background, at most
  every 10 minutes. A sleep session starts when the Mac goes to sleep while awake and ends at the next
  *full* wake. Dark wakes in between are counted, and their hardware reasons
  (`smc.sysState.Wake(…) wifibt SMC.OutboxNotEmpty E_RX_IP_PACKET`) become words ("Network traffic
  (Wi-Fi)"). Battery drain is only reported when the Mac stayed on battery the whole time; a charger
  connected mid-sleep would hide it.
- **Fast enough to not notice:** a week of log is tens of thousands of lines. The parser reads dates
  and searches by bytes instead of with `DateFormatter` and Foundation string search, and caches wake
  reasons, which made it about 12× faster.

All of the parsing and the decisions are in `DozeKit`, as plain value types. **16 tests** cover them, including the real
assertion list from the author's Mac:

```bash
cd DozeKit && swift test
```

## Build from source

Requires Xcode 16 or later and macOS 14+.

```bash
brew install xcodegen
xcodegen generate
open Doze.xcodeproj
```

`Doze -snapshot <folder>` renders the README screenshots from sample data and exits.

## Roadmap

- [ ] Notification when an app has held the Mac awake for over an hour on battery
- [ ] Per-app history: "Chrome kept your Mac awake 6 h this week"
- [ ] Homebrew cask
- [ ] Show the scheduled wake requests (`pmset -g sched`, "Wake Requests") ahead of time

## Known limitations

- **Not signed or notarized.** Release builds are ad-hoc signed by CI, so Gatekeeper warns on first
  launch: use **Open Anyway** in System Settings → Privacy & Security, or run `xattr -dr com.apple.quarantine /Applications/Doze.app`.
  Notarization needs a paid Apple Developer account.
- Wake reasons come from Apple's log text, which isn't a stable format. Unknown reasons are shown as
  their first raw token rather than guessed.
- Battery drain is shown in whole percent, as macOS logs it.

## Contributing

Bug reports and pull requests are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md). Wake reasons from
other Mac models are especially useful: paste the output of
`pmset -g log | grep -E "DarkWake|Wake  " | tail -20` into an issue.

## License

MIT © Monsef Kounka

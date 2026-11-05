# Tailscale Status

A tiny native menu bar indicator for [Tailscale](https://tailscale.com) on macOS.
See at a glance whether your tailnet is up without opening anything.

| Icon | Meaning |
| --- | --- |
| Shield with padlock (`lock.shield.fill`) | Connected |
| Shield with slash (`shield.slash`) | Disconnected, logged out or Tailscale isn't running |
| Shield with exclamation (`exclamationmark.shield.fill`) | Connected but Tailscale is reporting an issue |
| Pulsing outlined shield (`shield`) | Starting up |

Filled means active and outlined means inactive, the same convention macOS uses for Location Services.

**Option-click** the icon to connect or disconnect in one click. A normal click opens the menu:

- Current state with a switch to connect or disconnect, plus any warnings Tailscale reports
- This Mac's name and Tailscale IP (click to copy)
- Your tailnet and how many devices are online
- Open Tailscale, Launch at Login and Quit

## How it works

The app listens to Tailscale's own event stream (`tailscale debug watch-ipn`), so the icon updates the moment something changes. Each event triggers a `tailscale status --json` check, plus a safety recheck every 30 seconds. It's a single Swift file with no dependencies, no network access and no data collection.

## Requirements

- macOS 13 Ventura or later
- [Tailscale for macOS](https://tailscale.com/download/mac) (the App Store, standalone or Homebrew CLI versions all work)
- Xcode or the Xcode Command Line Tools to build

## Install

```bash
git clone https://github.com/cstace/TailscaleStatus.git
cd TailscaleStatus
./build.sh
```

This builds a universal app, installs it to `~/Applications` and launches it. Tick **Launch at Login** in the menu to start it automatically. To only build, run `./build.sh --no-install` and find the app in `build/`.

The app is ad-hoc signed rather than notarised, which is fine when you build it yourself.

## Customising the icons

The icons are [SF Symbols](https://developer.apple.com/sf-symbols/). Change the names in `symbolName` near the top of `Sources/main.swift` and run `./build.sh` again.

## Licence

MIT. See [LICENSE](LICENSE).

Tailscale is a trademark of Tailscale Inc. This project isn't affiliated with or endorsed by Tailscale.

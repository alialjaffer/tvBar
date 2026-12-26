<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/dark.svg">
    <img src="docs/logo/light.svg" alt="tvBar" width="660">
  </picture>
</h1>

tvBar is a native macOS menu bar app with **Keyboard + Mouse tracking** for LG webOS TVs—part of the `*Bar` family alongside [subBar](https://github.com/alialjaffer/subBar). It needs macOS 14 or later.

![tvBar macOS menu bar popover with Keyboard and Mouse tracking](docs/screenshots/overview.webp)

*There are [more feature cards in the gallery](docs/screenshots/README.md).*

## Features

- **Native macOS menu bar app** — pure Swift 6, SwiftUI & AppKit (`LSUIElement`), zero Electron or Node runtime
- **Mouse tracking** — click the trackpad surface to lock your Mac's mouse/trackpad to the LG Magic Remote cursor (60Hz coalesced movement, left-click = OK, right-click = Back, smooth scroll wheel, `Esc` to release)
- **Live keyboard tracking** — automatically detects when a TV text field opens and routes keystrokes via webOS IME, plus `⌘V` direct clipboard paste and a quick-send text bar
- **Mac-native remote controls** — symmetrical SF Symbols D-pad, real SSAP Volume & live Mute status, Play/Pause/Rewind, and Power Off
- **Local & resilient** — talks directly to your TV over local SSAP WebSockets (`wss://:3001` / `ws://:3000`) with automatic keepalives, wake recovery, and zero cloud dependencies

## Build & Install

```sh
# Build build/tvBar.app
make app

# Build and run
make run

# Build and install to /Applications/tvBar.app
make install

# Regenerate AppIcon.icns from Resources/AppIcon.svg
make icon

# Uninstall
make uninstall
```

## First-Time Pairing

1. Open **tvBar** from the menu bar, click the status pill to enter your LG TV's IP address, and click **Connect**.
2. Click **Accept** on the pairing prompt shown on your TV screen.
3. The pairing key is saved locally in `UserDefaults` so future connections happen automatically.

## Privacy

tvBar has no account and no analytics. It talks only to your LG TV on your local network.

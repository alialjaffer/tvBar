<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/dark.svg">
    <img src="docs/logo/light.svg" alt="tvBar" width="660">
  </picture>
</h1>

tvBar is a native macOS menu bar app with **Keyboard + Mouse tracking** for LG webOS TVs—part of the `*Bar` family alongside [subBar](https://github.com/alialjaffer/subBar). It needs macOS 26 or later.

![tvBar macOS menu bar popover with Keyboard and Mouse tracking](docs/screenshots/overview.webp)

*There are [more feature cards in the gallery](docs/screenshots/README.md).*

## Features

- **Native macOS menu bar app** — pure Swift 6, SwiftUI & AppKit (`LSUIElement`), zero Electron or Node runtime
- **Mouse tracking** — click the trackpad surface to lock your Mac's mouse/trackpad to the LG Magic Remote cursor (60Hz coalesced movement, left-click = OK, right-click = Back, smooth scroll wheel, `Esc` to release)
- **Live keyboard tracking** — automatically detects when a TV text field opens and routes keystrokes via webOS IME, plus `⌘V` direct clipboard paste and a quick-send text bar
- **Mac-native remote controls** — symmetrical SF Symbols D-pad, real SSAP Volume & live Mute status, Play/Pause/Rewind, and Power Off
- **Automation:** configurable global hotkeys, the bundled `tvbar` command, `tvbar://` links, and an optional local control server on `127.0.0.1` (off by default)
- **Local & resilient** — talks directly to your TV over local SSAP WebSockets (`wss://:3001` / `ws://:3000`) with automatic keepalives, wake recovery, and zero cloud dependencies

## Install

With [Homebrew](https://brew.sh):

```sh
brew install alialjaffer/tap/tvbar
ln -sfn "$(brew --prefix)/opt/tvbar/tvBar.app" /Applications/tvBar.app
open /Applications/tvBar.app
```

Homebrew builds tvBar from source, so it takes a minute or two. To update, run `brew update && brew upgrade tvbar`, then quit and reopen tvBar.

Or use the install script:

```sh
curl -fsSL https://raw.githubusercontent.com/alialjaffer/tvBar/main/install.sh | bash
```

Or ask a coding agent, which follows [AGENTS.md](AGENTS.md):

```text
Install tvBar from https://github.com/alialjaffer/tvBar following AGENTS.md.
```

<details>
<summary>Inspect first, manual build, updates, and uninstall</summary>

`install.sh` checks what you need, clones `~/tvBar` (or `TVBAR_DIR`), and runs `make icon && make install` (or pulls updates from a clean checkout). To read it first:

```sh
curl -fsSL https://raw.githubusercontent.com/alialjaffer/tvBar/main/install.sh -o install.sh && less install.sh
bash install.sh
```

There is no signed download, so tvBar builds from source on macOS 26+ (`xcode-select --install`, clone the repo, and run `make icon && make install` to install `/Applications/tvBar.app`).

**Keep the cloned folder** so tvBar can update itself. Click **Check for updates** in the footer—when a new version is available it switches to **Update** with a link to the changelog.

Run `make uninstall` to remove the app.

If you used Homebrew, run `brew uninstall tvbar && rm /Applications/tvBar.app` instead.

</details>

## First-Time Pairing

1. Open **tvBar** from the menu bar, click the status pill to enter your LG TV's IP address, and click **Connect**.
2. Click **Accept** on the pairing prompt shown on your TV screen.
3. The pairing key is saved in a private file in `~/Library/Application Support/tvBar` so future connections happen automatically.

## Privacy

tvBar has no account and no analytics. It talks only to your LG TV on your local network.

# tvBar Future Plans

A roadmap of self-contained native features, UX refinements, and engineering improvements for **tvBar**. Status below reflects `v0.7.2`.

All items are scoped to tvBar's core constraints:
- **macOS 26+ & Swift 6** (`@Observable`, SwiftUI in an AppKit menu bar panel). `Package.swift` and `Info.plist` require macOS 26 since v0.7.0, so new work may use macOS 26 APIs
- **Zero external SwiftPM dependencies** (built-in Apple frameworks only)
- **Unsigned / ad-hoc local builds** (`codesign --sign -`, no Apple Developer Team ID, no notarization, no entitlements requiring a signing team, no Accessibility/TCC permissions that reset on rebuild)
- **Local-only privacy** (no cloud services, analytics, or `sudo`)

---

## 1. Shipped

### v0.6.0
- Press-and-hold key repeat, long-press Power Off, More Keys drawer (CC, SAP, Q.Menu, Info, Guide, channel, color keys, Reboot TV)
- Sleep Timer, right-click menu bar quick menu, and Private Listening (SoundShare audio to the Mac)

### v0.6.1
- Picture & Sound presets (Picture Mode pills, OLED backlight slider, Sound Mode picker) and one-click Scenes (Scenes removed after v0.7.0)
- `⌘K` Command Palette for actions, scenes, apps, and HDMI inputs
- Bundled `tvbar` CLI helper (`Sources/tvBarCLI`, `tvbar-cli` product)
- DHCP UUID auto-follow: saved TVs track their SSDP UUID and follow the TV to a new IP, migrating the pairing key
- Dark-wake and reboot-safe Mac sleep sync (`screensDidWakeNotification`, `willPowerOffNotification`)

### v0.7.0
- macOS 26 minimum

| Item | What shipped |
| --- | --- |
| 1.1 Throttled volume slider | Outbound `setVolume` throttled to ~160 ms while dragging, inbound echoes ignored, final level flushed on release |
| 1.2 Launch at Login | `SMAppService.mainApp` toggle in Settings |
| 1.3 Wake coordination & OLED automation | One wake coordinator in `PowerSync` with retry backoff, driven by display wake so Power Nap dark wakes stay quiet. Optional OLED Screen Off on display sleep, respecting `onlySleepOnMacInput` |
| 1.4 Live subtitles & active-first sorting | Saved TVs show the connected TV first with a one-line live subtitle |
| 1.5 URL validation & feedback | Local URL validation, inline feedback, and `createToast(_:)` |
| 1.6 First-run discovery & TV management | Auto-scan on first launch (no hardcoded IP), rename, re-pair, and forget |
| 1.7 Debug log | Opt-in `~/Library/Logs/tvBar/tvbar.log` with auto-trimming and URL secret redaction |
| 1.8 Remote & capture gaps | Horizontal scroll while captured and an on-disk app icon cache |
| 2.1 Dual discovery | SSDP plus `NWBrowser` mDNS with MAC/model extraction, local-IP filtering, and LG/webOS filtering. The SSDP UUID from v0.6.1 is kept for DHCP auto-follow |
| 2.2 Local control plane | `tvbar://` URL scheme and an opt-in `127.0.0.1` JSON endpoint (`GET /health`, `POST /cmd`) with JSON-only, no-CORS, and 64 KiB limits |
| 2.3 Unused SSAP permissions | Live power state, energy saving in Settings (picture mode and backlight stay in the v0.6.1 Picture & Sound card), running-app dots with Force Quit, and toasts |
| 2.4 TV identity pinning & key storage | TOFU TLS leaf fingerprint pinning with Trust & Re-pair, and client keys in a `0600` file under `~/Library/Application Support/tvBar/`, shared by the app and the `tvbar` CLI through `Sources/TVBarStorage` |
| 2.5 Modular views & hotkeys | `PanelView` split into `HeaderBarView`, `ConnectionPanelView`, `RemoteControlsView`, `AppsAndInputsView`, `SettingsPopoverView` (plus the v0.6.x Picture & Sound, Scenes, and Command Palette views). Configurable Carbon hotkeys |
| 3.1 Unit tests | `tvBarTests` target and `make test` |
| 3.2 Release & install hygiene | `install-app.sh --check`, `build-app.sh --archive` with `SHA256SUMS`, single-instance guard |

### v0.7.1
- Menu bar icon and panel owned by tvBar (`MenuBarPanelController`), so global hotkeys can open the panel
- Voice through `DictationTranscriber`, which works with Siri and Dictation off, plus spoken volume amounts
- Wake TV in standby, the Screen Off permission, and controls that hide when a TV refuses them
- Local control server port fallback. Scenes removed

### v0.7.2
- Private Listening through the audio request LG TVs accept (`PrivateListening`)
- Feature checks on connect (`TVFeature`, `FeatureAvailability`) that hide what the TV does not offer, with a toggle in Settings

---

## 2. Remaining Ideas

### 2.1 Global Hotkey for the Command Palette
- **Goal:** Add a configurable Carbon hotkey that opens the panel with the `⌘K` palette focused.
- **Target files:** `Sources/tvBar/GlobalHotkey.swift`, `Sources/tvBar/PanelView.swift`
- **Effort:** Small
- **Constraints:** Keep using `RegisterEventHotKey`.

### 2.2 Siri and Shortcuts Actions (Parked)
- **Goal:** Control the TV by asking Siri, and show tvBar actions in Shortcuts and Spotlight.
- **Target files:** New App Intents file, `scripts/build-app.sh`
- **Effort:** Medium
- **Constraints:** App Intents need metadata from `appintentsmetadataprocessor`, which comes with Xcode and not with the Command Line Tools. Source and Homebrew builds would need that metadata prepared in advance. Check first that Siri accepts it from an ad-hoc signed app.
- **Until then:** A Shortcut that opens a `tvbar://` link can be run by name with Siri.

### 2.3 Tests for the v0.6.x Features
- **Goal:** Add unit tests for `SleepTimer` countdown, and `tvbar` CLI argument parsing.
- **Target files:** `Tests/tvBarTests/`
- **Effort:** Small–Medium
- **Constraints:** Run through `scripts/swiftpm.sh test`.

---

## 3. Explicit Non-Goals

- **Built-in AirPlay / Screen Mirroring / Media Transcoding Engine:** Implementing AirPlay 1/2, RAOP, ScreenCaptureKit, or VideoToolbox inside tvBar would add massive protocol complexity, trigger Screen Recording TCC resets on every ad-hoc rebuild, and bloat a lightweight remote-control utility.
- **External Media Proxies or `yt-dlp` Integration:** Embedding Python scripts, `yt-dlp`, or HLS header-rewriting HTTP proxies violates tvBar's zero-dependency, self-contained Swift architecture.
- **Mandatory macOS Keychain Storage on Unsigned Builds:** Without a stable Apple Developer signing certificate, Keychain ACLs break on every local rebuild and nag the user with password prompts. Use `0600` app-support storage plus TLS certificate / MAC identity pinning instead.
- **Accessibility-API-Dependent Features:** Avoid global `CGEventTap` or Accessibility-gated automation so unsigned local rebuilds never force users to re-grant Privacy & Security permissions.
- **Cloud Accounts, Telemetry, or Cross-Platform Linux/Windows Frontends:** tvBar remains a local-only, native macOS 26+ SwiftUI menu bar app for LG webOS TVs.

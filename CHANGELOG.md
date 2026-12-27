# Changelog

## v0.7.2

- Private Listening works: tvBar now asks for the audio in the way LG TVs expect. If v0.7.1 hid the headphones button, it comes back
- tvBar checks what your TV offers each time it connects and hides the controls that can't work, before you try them. Click the refresh button to check again. To show them all, turn off "Hide unavailable features" in Settings
- The "Force typing" and "Check for updates" labels no longer wrap or get cut off, and the TV name has more room while the sleep timer runs

## v0.7.1

- The `⌘⇧T` and pointer capture hotkeys now open the panel, and long panels scroll instead of running off the screen
- Voice works with Siri and Dictation turned off, asks only for the microphone, and no longer crashes after you allow access
- The local control server starts reliably. If its port is in use, tvBar tries the next nine and shows the one it chose in Settings
- `⌘K` puts the cursor in the search field
- tvBar saves your TV's certificate and MAC address as soon as it connects, and tells you when the TV has "Turn on via Wi-Fi" switched off
- Sound output shows and offers TV + External Speaker
- Wake TV appears as soon as the TV is off or in standby, and is also in the right-click menu
- Say "volume 50", "volume up by 10", "volume down", or "mute" to control the volume by voice
- Screen Off works on newer LG TVs that need a separate permission for it, and its button now looks like a TV
- The backlight and energy saving levels show on TVs that hide the picture mode from apps
- When a TV doesn't let apps change picture or sound settings, or doesn't support Private Listening, tvBar tells you once and hides those controls. Pair again to bring them back
- Removed Scenes. `⌘K` still finds actions, apps, and inputs, and its button is now a full-width search bar

## v0.7.0

- tvBar needs macOS 26 or later. Earlier versions still work on macOS 14 and 15
- Pair once and stay paired: tvBar remembers each TV's certificate and asks before it trusts a different device at a saved address. Pairing keys now live in a private file in `~/Library/Application Support/tvBar` instead of plain preferences, and older keys move over on their own
- Find TVs faster with Bonjour discovery alongside the existing scan. First launch scans for your TV instead of guessing an address
- Saved TVs list the TV you are using first, can be renamed, and can be forgotten or re-paired from the same menu
- Your Mac wakes your TV more reliably: reconnects retry after wake, and an optional setting turns the OLED screen off when your Mac's display sleeps and back on when it wakes
- Control tvBar from the keyboard with configurable global hotkeys for showing the panel (`⌘⇧T` by default), Screen Off, Mute, the Mac input, and pointer capture. These need no Accessibility permission
- Settings now has energy saving, plus Launch at Login and a debug log you can open from the panel
- Apps that are running on the TV show a dot, and you can right-click one to close it
- Open pages from the clipboard on the TV with a link check first, and send short toast messages to the TV
- Added the `tvbar://` URL scheme (`open?url=`, `screen/on`, `screen/off`, `input/mac`, `input/<id>`, `volume/<0-100>`, `button/<name>`, `toast?msg=`) for Shortcuts, Raycast, and Alfred
- Added an optional local control server on `127.0.0.1` (off by default) that accepts JSON commands for scripts and shows its status in Settings
- Volume slider drags are smoother, horizontal scroll works while the pointer is captured, and app icons are cached on disk
- Added `make test`, `make check`, and `make release`. `scripts/install-app.sh --check` previews an install and `scripts/build-app.sh --archive` writes a zip with checksums

## v0.6.1

- Added collapsible Picture & Sound presets with one-click Picture Mode pills (Cinema, Filmmaker, Game, Vivid, Standard), OLED Backlight slider, and Sound Mode picker
- Added one-click TV Scenes (Movie Night, Gaming, Audio Only) and a `⌘K` Command Palette to search and trigger actions, scenes, apps, and HDMI inputs
- Added bundled `tvbar` CLI helper (`tvBar.app/Contents/Helpers/tvbar`) for controlling your TV from Terminal, Raycast, Alfred, or Shortcuts
- Added DHCP UUID Auto-Follow: tvBar stores each discovered TV's SSDP UUID and automatically updates its saved IP, migrates its pairing key, and reconnects if your router reassigns its IP address
- Made Mac sleep sync dark-wake and reboot-safe: TV wake now triggers on display wake (`screensDidWakeNotification`) instead of background Power Nap dark wakes, and shutdown/reboot (`willPowerOffNotification`) cancels sleep sync cleanly

![Picture presets and every extra key](https://raw.githubusercontent.com/alialjaffer/tvBar/main/docs/screenshots/features/picture-and-keys.webp)
![Search everything with Cmd+K](https://raw.githubusercontent.com/alialjaffer/tvBar/main/docs/screenshots/features/scenes-and-palette.webp)

## v0.6.0

- You can install tvBar with Homebrew: `brew install alialjaffer/tap/tvbar`
- Added press-and-hold key repeat on D-pad navigation and Volume buttons with automatic cancellation on release or focus loss
- Added long-press safety (~0.9s hold with progress indicator) on Power Off to prevent accidental TV shutdowns
- Added collapsible More Keys drawer with CC, SAP, Q.Menu, Info, Guide, Channel Up/Down, Stop, Fast Forward, Color keys, and Reboot TV
- Added Sleep Timer picker (15m, 30m, 60m, 90m, Cancel) with a live countdown pill and 1-minute on-TV toast warning before powering off
- Added right-click Menu Bar quick-menu for Mute/Unmute, Screen Off/On, 30-minute Sleep Timer, Power Off, and Quit
- Added Private Listening (SoundShare PCM streaming) to stream TV audio directly to your Mac's speakers or headphones with a header toggle and live status banner

![Control audio or listen on your Mac](https://raw.githubusercontent.com/alialjaffer/tvBar/main/docs/screenshots/features/audio-and-listening.webp)

## v0.5.0

- Added OLED Screen Off / On toggle next to Power Off (with version-aware `tvpower` / `tv.power` routing) and `"Turning off…"` state
- Added continuous Volume slider, AVR / External audio fallback badge, and Sound Output picker (TV Speaker, HDMI ARC, Optical, Bluetooth Soundbar, Headphones)
- Added URL / YouTube deep-link button in the quick text bar to open URLs from the text box or clipboard directly on the TV
- Added real cached TV app icons and right-click Pin/Unpin favorite apps
- Added PIN pairing fallback in the connection panel for TVs that prefer PIN entry
- Added manual MAC address editor, directed-subnet Wake-on-LAN, per-interface SSDP discovery, and Mobile TV On hint
- Added designated Mac HDMI input with one-click `"Mac"` quick switch and sleep sync safety guards ("Only sleep on Mac input" and "Switch on wake")
- Preserved cached Apps & Inputs at reduced opacity while offline so the UI stays honest

## v0.4.2

- Homebrew copies of tvBar now show the `brew` command to update, and only when the tap has the new version
- Copies built from a cloned folder now offer released versions only, not every commit
- `install.sh` installs the latest release

## v0.4.1

- Fix pairing failure (`403 blacklisted certificate`) on newer LG webOS 22+/25/26 firmware by switching to an unsigned registration manifest
- Move GitHub Release workflow to `ubuntu-latest` without relying on GitHub's macOS runner queue

## v0.4.0

- Added live TV volume numeric readout alongside the remote controls with smooth numeric transitions
- Added on-device voice-to-text dictation and voice commands (`play`, `pause`, `mute`, `volume up/down`, `home`, `back`, `open/launch <app>`, `power off`) via the microphone button in the quick text bar
- Added global `Cmd+Shift+T` hotkey to toggle tvBar from anywhere (no Accessibility permissions required)
- Added optional "Sync with Mac sleep" toggle to power off the TV on Mac sleep and send Wake-on-LAN on wake

## v0.3.0

- Added Saved TVs management and automatic SSDP local network discovery to find and switch between LG webOS TVs by name
- Added Wake-on-LAN ("Wake TV") support with automatic ARP MAC address lookup and persistence when connected
- Added collapsible Apps & Inputs launcher with tactile pills for HDMI inputs and installed TV apps, highlighting the active app

## v0.1.0

- Native macOS menu bar app for controlling LG webOS TVs with your Mac's mouse and keyboard
- Cursor lock with smooth 60Hz pointer tracking, left-click select, right-click Back, and scroll wheel
- Automatic typing mode detection when a TV text box opens, plus quick paste bar and `Cmd+V` clipboard paste
- Mac-native remote controls with D-pad, Volume, live Mute status, Media playback, and Power Off
- Automatic keepalives, wake recovery, and in-app update checker with changelog link

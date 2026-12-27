# Changelog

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

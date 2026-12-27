# Instructions for agents

tvBar is a native macOS menu bar app written in Swift for controlling LG webOS TVs with your Mac's keyboard and mouse. People install it by building it from this repository. There is no signed download and no Apple Developer account.

## Install it for a user

1. Check that the Mac runs macOS 26 or later: `sw_vers -productVersion`.
2. Check for the build tools: `xcode-select -p`. If that fails, ask the user to run `xcode-select --install` and to finish the installer.
3. Read `Makefile` and the files in `scripts` before you run them, and tell the user what they do.
4. Run `make icon && make install`. It generates `Resources/AppIcon.icns`, builds `build/tvBar.app`, replaces `/Applications/tvBar.app`, and opens it. Tell the user to keep this folder, because tvBar pulls and builds updates in it.
5. Check that it runs: `pgrep -x tvBar`. If the user cannot see the icon, ask whether they use a menu bar manager such as Bartender, because those hide new icons.

A local build has no quarantine flag, so macOS does not block it. If macOS does block the app, the copy did not come from this build. Do not clear the flag. Build the app again from source.

## Do not do these things

- Do not use `sudo`. Nothing here needs it.
- Do not run `xattr -d com.apple.quarantine`, `spctl`, or `csrutil`, and do not change Gatekeeper settings.
- Do not install a copy of tvBar that somebody else built.
- Do not change files in `/Library/Developer`. `scripts/swiftpm.sh` already works around the known faults there.

## Remove it

Run `make uninstall`. It stops `tvBar` and deletes `/Applications/tvBar.app`.

## Change the code

| File | Content |
| --- | --- |
| `Sources/tvBar/WebOSClient.swift` | Local LG webOS SSAP & pointer WebSocket client and keepalives |
| `Sources/TVBarStorage/ClientKeyStore.swift` | Pairing key file shared by the app and the `tvbar` CLI |
| `Sources/tvBarCLI/main.swift` | Bundled `tvbar` CLI |
| `Sources/tvBar/LocalControlServer.swift` | `tvbar://` commands and the optional loopback JSON server |
| `Sources/tvBar/CaptureTrackpadView.swift` | Native macOS mouse cursor lock, 60Hz delta coalescing, scroll, and keyboard capture |
| `Sources/tvBar/PanelView.swift` | Main menu bar popover UI |
| `Sources/tvBar/Palette.swift` | Cursor Buddy single-theme palette |
| `Sources/tvBar/MenuBarIcon.swift` | Custom `NSBezierPath` template menu bar icon |
| `Sources/tvBar/UpdateModel.swift` | Git checkout & GitHub Releases update checker |
| `Sources/tvBar/tvBarApp.swift` | `@main` entry point that connects the models, menu bar icon, and panel |
| `Sources/tvBar/MenuBarPanelController.swift` | Menu bar icon and the panel window it opens |
| `Sources/tvBar/TVIdentityCoordinator.swift` | Saves each TV's certificate and MAC address |
| `Sources/tvBar/SpeechListener.swift` | Microphone capture and on-device speech recognition |
| `Sources/MakeIcon/main.swift` | Renders `Resources/AppIcon.svg` into `AppIcon.iconset` |

- Build with `scripts/swiftpm.sh`, not with `swift` directly.
- When users can notice a change, add a line to `CHANGELOG.md` under `## Unreleased`. Write what they can do now, not what the code does. To release, rename that heading to the new version, such as `## v0.6.0`.
- Commit with a one-line message and no AI attribution.

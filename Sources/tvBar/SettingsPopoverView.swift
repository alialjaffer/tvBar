import AppKit
import SwiftUI

struct SettingsPopoverView: View {
    let client: WebOSClient
    @Bindable var features: FeatureAvailability
    @Bindable var ui: PanelState
    @Bindable var powerSync: PowerSync
    @Bindable var hotkey: GlobalHotkey
    @Bindable var localControl: LocalControlServer

    private let palette = TVBarPalette.signature

    private var localControlStatus: String {
        guard let activePort = localControl.activePort else {
            return "Starting on 127.0.0.1:\(localControl.port)…"
        }
        return activePort == localControl.port
            ? "Listening on 127.0.0.1:\(activePort) · tvbar:// enabled"
            : "Listening on 127.0.0.1:\(activePort) · \(localControl.port) was in use"
    }

    private var hiddenFeatures: String? {
        guard features.hidesUnavailable, !features.unavailable.isEmpty else { return nil }
        return features.unavailable.map(\.title).sorted().joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Settings")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.text)

            // Power & Sleep Sync
            HStack(spacing: 6) {
                Text("Sync with Mac sleep")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Toggle("", isOn: $powerSync.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(palette.good)
            }
            .help("Turn TV off when Mac sleeps and wake on Mac wake")

            if powerSync.isEnabled {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Text("Only sleep on Mac input")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.mutedText)
                            .lineLimit(1)
                        Toggle("", isOn: $powerSync.onlySleepOnMacInput)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .tint(palette.good)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Text("Switch on wake")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.mutedText)
                            .lineLimit(1)
                        Toggle("", isOn: $powerSync.switchToMacOnWake)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .tint(palette.good)
                    }
                }
                .padding(.leading, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            HStack(spacing: 6) {
                Text("Blank OLED on display sleep")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Toggle("", isOn: $powerSync.displaySleepOLED)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(palette.good)
            }
            .help("Turn off OLED screen when Mac display sleeps and restore on wake")

            // Launch at Login
            HStack(spacing: 6) {
                Text("Launch at login")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { ui.launchAtLogin },
                        set: { ui.setLaunchAtLogin($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(palette.good)
            }
            .help("Start tvBar automatically when you log in")

            if let loginErr = ui.launchAtLoginError {
                Text(loginErr)
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.critical)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 6) {
                Text("Hide unavailable features")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Toggle("", isOn: $features.hidesUnavailable)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(palette.good)
            }
            .help("Hide the controls your TV doesn't offer to apps. tvBar checks when it connects. Click the refresh button to check again")

            if let hiddenFeatures {
                Text("Hidden for this TV: \(hiddenFeatures)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Debug Logging
            HStack(spacing: 6) {
                Text("Debug logging")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                if ui.debugLoggingEnabled {
                    Button("Open log") {
                        DiagnosticsLog.openLogFile()
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                    .help("Open tvbar.log (secrets redacted automatically)")
                }
                Spacer()
                Toggle("", isOn: $ui.debugLoggingEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(palette.good)
            }
            .help("Write redacted diagnostics to ~/Library/Logs/tvBar/tvbar.log")

            // Display controls. Picture Mode and Backlight live in the Picture & Sound card.
            if client.status == .connected, client.features.shows(.settings) {
                Divider().overlay(palette.border.opacity(0.6))
                Text("Display")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.text)

                HStack(spacing: 6) {
                    Menu {
                        ForEach(WebOSClient.energySavingOptions, id: \.self) { level in
                            Button(level.replacingOccurrences(of: "_", with: " ").capitalized) {
                                client.setEnergySaving(level)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "leaf")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(client.energySaving?.replacingOccurrences(of: "_", with: " ").capitalized ?? "Energy")
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.control))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Spacer()
                }
            }

            // Global Hotkeys (Item 2.5)
            Divider().overlay(palette.border.opacity(0.6))
            HStack {
                Text("Global Hotkeys")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.text)
                Spacer()
                Button("Reset all") {
                    stopRecording()
                    hotkey.resetAllBindings()
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(palette.mutedText)
                .buttonStyle(.plain)
            }

            VStack(spacing: 4) {
                ForEach(HotkeyAction.allCases, id: \.self) { action in
                    hotkeyRow(for: action)
                }
            }

            // Local Control Plane (Item 2.2)
            Divider().overlay(palette.border.opacity(0.6))
            HStack(spacing: 6) {
                Text("Local HTTP control (127.0.0.1)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                Spacer()
                Toggle("", isOn: $localControl.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(palette.good)
            }
            .help("Expose loopback-only JSON endpoint on 127.0.0.1:\(localControl.activePort ?? localControl.port) (no CORS)")

            if let err = localControl.lastError {
                Text(err)
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.critical)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if localControl.isEnabled {
                Text(localControlStatus)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(palette.mutedText)
                    .lineLimit(1)
            } else {
                Text("tvbar:// URL scheme active · HTTP server off")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.mutedText)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
        .onDisappear {
            stopRecording()
        }
    }

    private func hotkeyRow(for action: HotkeyAction) -> some View {
        let isRecording = ui.recordingHotkeyAction == action
        let label = isRecording ? "Press keys…" : (hotkey.binding(for: action)?.displayString ?? "None")

        return HStack(spacing: 6) {
            Text(action.title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)

            Spacer()

            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording(for: action)
                }
            } label: {
                Text(label)
                    .font(.system(size: 9.5, weight: .semibold, design: isRecording ? .default : .monospaced))
                    .foregroundStyle(isRecording ? palette.accentText : palette.text)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isRecording ? palette.accent : palette.control)
                    )
            }
            .buttonStyle(.plain)
            .help("Click to record shortcut · Esc to cancel")

            if hotkey.binding(for: action) != nil {
                Button {
                    hotkey.setBinding(nil, for: action)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                }
                .buttonStyle(.plain)
                .help("Clear shortcut")
            }

            Button {
                hotkey.resetBinding(for: action)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(palette.mutedText)
            }
            .buttonStyle(.plain)
            .help("Reset to default")
        }
    }

    private func startRecording(for action: HotkeyAction) {
        stopRecording()
        ui.recordingHotkeyAction = action
        ui.hotkeyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape cancels
                stopRecording()
                return nil
            }
            if event.keyCode == 51 || event.keyCode == 117 { // Backspace/Delete clears
                hotkey.setBinding(nil, for: action)
                stopRecording()
                return nil
            }
            let carbonMods = KeyShortcut.carbonModifiers(from: event.modifierFlags)
            guard carbonMods != 0 else { return nil }
            let shortcut = KeyShortcut(keyCode: UInt32(event.keyCode), modifiers: carbonMods)
            hotkey.setBinding(shortcut, for: action)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor = ui.hotkeyEventMonitor {
            NSEvent.removeMonitor(monitor)
            ui.hotkeyEventMonitor = nil
        }
        ui.recordingHotkeyAction = nil
    }
}

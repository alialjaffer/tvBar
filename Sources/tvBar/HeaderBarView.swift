import SwiftUI

struct HeaderBarView: View {
    let client: WebOSClient
    @Bindable var ui: PanelState
    let savedTVs: SavedTVStore
    @Bindable var sleepTimer: SleepTimer
    @Bindable var privateListening: PrivateListening

    private let palette = TVBarPalette.signature

    private var currentSavedTV: SavedTV? {
        savedTVs.savedTV(forIP: client.ip)
    }

    private var statusColor: Color {
        switch client.status {
        case .connected:
            if client.isScreenOff { return palette.mutedText }
            return client.pointerReady ? palette.good : palette.warning
        case .connecting, .pairing: return palette.warning
        case .disconnected: return palette.mutedText
        case .error: return palette.critical
        }
    }

    private var currentHeaderTitle: String {
        if client.status == .connected && client.pointerReady {
            let base = currentSavedTV?.name ?? client.ip
            if client.isScreenOff {
                return "\(base) · Off"
            }
            return base
        }
        if client.status == .connected, let state = client.powerState, !state.isEmpty {
            return state
        }
        return client.status.label
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("tvBar")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(palette.text)
                .fixedSize()

            Button {
                ui.showConnectionRow.toggle()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(currentHeaderTitle)
                        .font(.system(size: 11, weight: .medium, design: currentSavedTV == nil ? .monospaced : .default))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                    Image(systemName: ui.showConnectionRow ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(palette.mutedText)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(palette.card))
                .overlay(Capsule().strokeBorder(palette.border, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .help("Saved TVs and scan")
            .layoutPriority(1)

            Spacer(minLength: 0)

            SleepTimerMenu(client: client, sleepTimer: sleepTimer)

            if client.features.shows(.privateListening) {
                Button {
                    privateListening.toggle(client: client)
                } label: {
                    Group {
                        if privateListening.isConnecting {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "headphones")
                                .font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .frame(width: 26, height: 26)
                }
                .buttonStyle(TactileKeyButtonStyle(
                    palette: palette,
                    isHovered: ui.hoveredID == "private-listening",
                    isAccent: privateListening.isActive,
                    cornerRadius: 13
                ))
                .onHover { ui.setHover("private-listening", $0) }
                .disabled(client.status != .connected && !privateListening.isActive && !privateListening.isConnecting)
                .help(privateListening.isActive ? "Stop Private Listening (TV audio on Mac)" : "Stream TV audio to Mac headphones (Private Listening)")
                .accessibilityLabel(privateListening.isActive ? "Stop Private Listening" : "Start Private Listening")
            }

            Button {
                ui.showSettings.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "settings", isAccent: ui.showSettings, cornerRadius: 13))
            .onHover { ui.setHover("settings", $0) }
            .help("Settings, hotkeys, and OLED controls")
            .accessibilityLabel("Settings")

            Button {
                client.connect()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "reconnect", cornerRadius: 13))
            .onHover { ui.setHover("reconnect", $0) }
            .help("Reconnect and check which features your TV offers")
        }
    }
}

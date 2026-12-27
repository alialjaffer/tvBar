import SwiftUI

struct AppsAndInputsView: View {
    let client: WebOSClient
    @Bindable var ui: PanelState
    let savedTVs: SavedTVStore
    @Bindable var appIcons: AppIconCache
    @Bindable var favorites: FavoriteAppsStore
    let activeForegroundLabel: String?

    private let palette = TVBarPalette.signature

    private var currentMacInputId: String? {
        guard let id = savedTVs.savedTV(forIP: client.ip)?.macInputId, !id.isEmpty else { return nil }
        return id
    }

    var body: some View {
        let isOffline = client.status != .connected
        let orderedApps = favorites.ordered(client.apps)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    ui.showAppsAndInputs.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.accent)
                        Text("Apps & Inputs")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.text)

                        if let active = activeForegroundLabel {
                            Text(active)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.accent)
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(palette.accent.opacity(0.12)))
                        }

                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let macInputId = currentMacInputId {
                    Button {
                        client.switchInput(macInputId)
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "desktopcomputer")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Mac")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                    }
                    .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "mac-input", cornerRadius: 7))
                    .onHover { ui.setHover("mac-input", $0) }
                    .disabled(isOffline)
                    .opacity(isOffline ? 0.45 : 1.0)
                    .help("Switch TV to designated Mac HDMI input")
                }

                Button {
                    ui.showAppsAndInputs.toggle()
                } label: {
                    Image(systemName: ui.showAppsAndInputs ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                }
                .buttonStyle(.plain)
            }

            if ui.showAppsAndInputs {
                if client.inputs.isEmpty && client.apps.isEmpty {
                    Text(client.status == .connected ? "Loading TV apps and HDMI inputs…" : "Connect to your TV to launch apps or switch HDMI inputs.")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.mutedText)
                        .padding(.vertical, 2)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        if !client.inputs.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Inputs", systemImage: "cable.connector")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.mutedText)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 5) {
                                        ForEach(client.inputs) { input in
                                            let isActive = client.foregroundAppId == input.appId
                                            let isMacInput = currentMacInputId == input.id
                                            let hoverKey = "input-\(input.id)"
                                            Button {
                                                client.switchInput(input.id)
                                            } label: {
                                                HStack(spacing: 4) {
                                                    if isMacInput {
                                                        Image(systemName: "desktopcomputer")
                                                            .font(.system(size: 9, weight: .semibold))
                                                    } else if input.connected {
                                                        Circle()
                                                            .fill(isActive ? palette.accentText : palette.good)
                                                            .frame(width: 5.5, height: 5.5)
                                                    }
                                                    Text(input.label)
                                                        .font(.system(size: 11, weight: .semibold))
                                                        .lineLimit(1)
                                                }
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 5)
                                            }
                                            .buttonStyle(TactileKeyButtonStyle(
                                                palette: palette,
                                                isHovered: ui.hoveredID == hoverKey,
                                                isAccent: isActive,
                                                cornerRadius: 8
                                            ))
                                            .onHover { ui.setHover(hoverKey, $0) }
                                            .contextMenu {
                                                if isMacInput {
                                                    Button("Clear Mac Input") {
                                                        savedTVs.updateMacInput(nil, forIP: client.ip)
                                                    }
                                                } else {
                                                    Button("Set as Mac Input") {
                                                        savedTVs.updateMacInput(input.id, forIP: client.ip)
                                                    }
                                                }
                                            }
                                            .help("Switch to \(input.label) · Right-click to set as Mac input")
                                        }
                                    }
                                }
                            }
                        }

                        if !orderedApps.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Apps", systemImage: "square.grid.3x3")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.mutedText)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 5) {
                                        ForEach(orderedApps) { app in
                                            let isActive = client.foregroundAppId == app.id
                                            let isRunning = isActive || client.runningAppIDs.contains(app.id)
                                            let isPinned = favorites.isPinned(app.id)
                                            let hoverKey = "app-\(app.id)"
                                            Button {
                                                client.launchApp(app.id)
                                            } label: {
                                                HStack(spacing: 5) {
                                                    if isRunning && !isActive {
                                                        Circle()
                                                            .fill(palette.good)
                                                            .frame(width: 5, height: 5)
                                                    }
                                                    if let icon = appIcons.image(for: app.iconURL) {
                                                        Image(nsImage: icon)
                                                            .resizable()
                                                            .aspectRatio(contentMode: .fill)
                                                            .frame(width: 14, height: 14)
                                                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                                    }
                                                    Text(app.title)
                                                        .font(.system(size: 11, weight: .semibold))
                                                        .lineLimit(1)
                                                    if isPinned {
                                                        Image(systemName: "pin.fill")
                                                            .font(.system(size: 8, weight: .semibold))
                                                            .foregroundStyle(isActive ? palette.accentText.opacity(0.85) : palette.accent)
                                                    }
                                                }
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 5)
                                            }
                                            .buttonStyle(TactileKeyButtonStyle(
                                                palette: palette,
                                                isHovered: ui.hoveredID == hoverKey,
                                                isAccent: isActive,
                                                cornerRadius: 8
                                            ))
                                            .onHover { ui.setHover(hoverKey, $0) }
                                            .contextMenu {
                                                Button(isPinned ? "Unpin Favorite" : "Pin to Front") {
                                                    favorites.togglePin(app.id)
                                                }
                                                if isRunning {
                                                    Divider()
                                                    Button("Force Quit", role: .destructive) {
                                                        client.closeApp(app.id)
                                                    }
                                                }
                                            }
                                            .help(isRunning ? "Switch to \(app.title) · Running · Right-click to pin or force quit" : "Launch \(app.title) · Right-click to pin")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .opacity(isOffline ? 0.45 : 1.0)
                    .disabled(isOffline)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
    }
}

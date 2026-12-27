import SwiftUI

struct ConnectionPanelView: View {
    let client: WebOSClient
    @Bindable var ui: PanelState
    @Bindable var savedTVs: SavedTVStore
    @Bindable var discovery: TVDiscovery
    let activeForegroundLabel: String?
    let soundOutputLabel: String
    let connectManualIP: () -> Void
    let connectSavedTV: (String, String, String?, String?) -> Void
    let submitPairingPIN: () -> Void
    let saveManualMAC: () -> Void

    private let palette = TVBarPalette.signature

    private var currentSavedTV: SavedTV? {
        savedTVs.savedTV(forIP: client.ip)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !savedTVs.savedTVs.isEmpty {
                VStack(spacing: 4) {
                    ForEach(savedTVs.sortedActiveFirst(activeIP: client.ip)) { tv in
                        savedTVRow(tv)
                    }
                }
            }

            HStack(spacing: 6) {
                Button {
                    discovery.scan()
                } label: {
                    HStack(spacing: 5) {
                        if discovery.isScanning {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(discovery.isScanning ? "Scanning…" : "Scan for TVs")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "scan", cornerRadius: 8))
                .onHover { ui.setHover("scan", $0) }
                .disabled(discovery.isScanning)
                .help("Scan local network for LG webOS TVs")
            }

            let unsavedDiscovered = discovery.discovered.filter { found in
                !savedTVs.savedTVs.contains(where: { $0.ip == found.ip })
            }
            if !unsavedDiscovered.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Discovered")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                        .padding(.horizontal, 2)

                    ForEach(unsavedDiscovered) { tv in
                        discoveredTVRow(tv)
                    }
                }
            }

            HStack(spacing: 6) {
                TextField("Manual TV IP address", text: $ui.ipDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.background))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
                    .onSubmit { connectManualIP() }

                Button(action: connectManualIP) {
                    Text("Connect")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                }
                .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "connect", isAccent: true, cornerRadius: 8))
                .onHover { ui.setHover("connect", $0) }
            }

            HStack(spacing: 6) {
                Button {
                    let target = ui.ipDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    client.connectWithPIN(to: target.isEmpty ? nil : target)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Pair with PIN")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                }
                .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "pair-pin", cornerRadius: 7))
                .onHover { ui.setHover("pair-pin", $0) }
                .help("Pair using an on-screen 8-digit PIN instead of prompt")

                Spacer()
            }

            if client.isAwaitingPin {
                HStack(spacing: 6) {
                    TextField("Enter TV PIN", text: $ui.pinDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(palette.text)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.background))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.accent.opacity(0.6), lineWidth: 0.9))
                        .onSubmit { submitPairingPIN() }

                    Button(action: submitPairingPIN) {
                        Text("Submit")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                    }
                    .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "submit-pin", isAccent: true, cornerRadius: 8))
                    .onHover { ui.setHover("submit-pin", $0) }
                }
            }

            if currentSavedTV != nil {
                HStack(spacing: 6) {
                    Text("MAC")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                        .frame(width: 28, alignment: .leading)

                    TextField("AA:BB:CC:DD:EE:FF", text: $ui.macDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.text)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.background))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
                        .onSubmit { saveManualMAC() }

                    Button(action: saveManualMAC) {
                        Text("Save")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                    }
                    .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "save-mac", cornerRadius: 7))
                    .onHover { ui.setHover("save-mac", $0) }
                    .help("Save MAC address for Wake-on-LAN")
                }
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
    }

    private func subtitle(for tv: SavedTV) -> String {
        if tv.ip == client.ip {
            switch client.status {
            case .connected:
                var parts: [String] = []
                if let fg = activeForegroundLabel { parts.append(fg) }
                if client.isMuted {
                    parts.append("Muted")
                } else if let vol = client.volume {
                    parts.append("Vol \(vol)")
                }
                if client.soundOutput != nil {
                    parts.append(soundOutputLabel)
                }
                if client.isScreenOff {
                    parts.append("Screen Off")
                }
                return parts.isEmpty ? tv.ip : parts.joined(separator: " · ")
            case .pairing:
                return client.isAwaitingPin ? "Waiting for PIN…" : "Accept on TV…"
            case .connecting:
                return "Connecting…"
            case .error:
                return "Unreachable · \(tv.ip)"
            case .disconnected:
                break
            }
        }
        var parts = [tv.ip]
        if tv.macAddress != nil { parts.append("WoL") }
        if tv.tlsCertFingerprint != nil { parts.append("Pinned") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func savedTVRow(_ tv: SavedTV) -> some View {
        let isActive = tv.ip == client.ip
        let hoverKey = "saved-\(tv.id)"

        if ui.renamingTVID == tv.id {
            HStack(spacing: 6) {
                TextField("TV name", text: $ui.renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.background))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(palette.accent.opacity(0.6), lineWidth: 0.9))
                    .onSubmit {
                        savedTVs.rename(id: tv.id, to: ui.renameDraft)
                        ui.renamingTVID = nil
                    }
                Button("Save") {
                    savedTVs.rename(id: tv.id, to: ui.renameDraft)
                    ui.renamingTVID = nil
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
                Button("Cancel") {
                    ui.renamingTVID = nil
                }
                .font(.system(size: 10.5))
                .foregroundStyle(palette.mutedText)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
        } else {
            HStack(spacing: 6) {
                Button {
                    connectSavedTV(tv.ip, tv.name, nil, nil)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: isActive && client.status == .connected ? "checkmark.circle.fill" : "tv")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(isActive ? palette.accent : palette.secondaryText)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(tv.name)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                            Text(subtitle(for: tv))
                                .font(.system(size: 10))
                                .foregroundStyle(palette.mutedText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(ui.hoveredID == hoverKey ? palette.controlHover : (isActive ? palette.accent.opacity(0.10) : Color.clear))
                    )
                }
                .buttonStyle(.plain)
                .onHover { ui.setHover(hoverKey, $0) }
                .contextMenu {
                    Button("Rename…") {
                        ui.renameDraft = tv.name
                        ui.renamingTVID = tv.id
                    }
                    Button("Re-pair (Reset Identity)") {
                        client.forgetCredentials(for: tv.ip)
                        savedTVs.clearIdentity(id: tv.id)
                        client.connect(to: tv.ip)
                    }
                    Divider()
                    Button("Forget TV", role: .destructive) {
                        client.forgetCredentials(for: tv.ip)
                        savedTVs.forget(id: tv.id)
                    }
                }

                Button {
                    client.forgetCredentials(for: tv.ip)
                    savedTVs.forget(id: tv.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(ui.hoveredID == "rm-\(tv.id)" ? palette.critical.opacity(0.12) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .onHover { ui.setHover("rm-\(tv.id)", $0) }
                .help("Forget saved TV")
            }
        }
    }

    private func discoveredTVRow(_ tv: DiscoveredTV) -> some View {
        let hoverKey = "disc-\(tv.id)"
        return Button {
            connectSavedTV(tv.ip, tv.name, tv.macAddress, tv.uuid)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.good)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tv.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Text(tv.ip)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(palette.mutedText)
                }
                Spacer()
                Text("Add")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.accent)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ui.hoveredID == hoverKey ? palette.controlHover : palette.background.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(palette.border.opacity(0.6), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .onHover { ui.setHover(hoverKey, $0) }
    }
}

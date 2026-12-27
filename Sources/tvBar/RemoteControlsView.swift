import SwiftUI

struct RemoteControlsView: View {
    let client: WebOSClient
    @Bindable var ui: PanelState
    let soundOutputSymbol: String
    let soundOutputLabel: String

    private let palette = TVBarPalette.signature

    private var volumeBinding: Binding<Double> {
        Binding(
            get: { ui.isDraggingVolume ? ui.volumeDraft : Double(client.volume ?? 0) },
            set: { newValue in
                if ui.isDraggingVolume {
                    ui.volumeDraft = newValue
                    client.updateVolumeDuringDrag(Int(newValue.rounded()))
                } else {
                    client.setVolume(Int(newValue.rounded()))
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                // Symmetrical 3x3 D-pad & nav cluster
                Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                    GridRow {
                        iconKey("arrow.uturn.backward", "BACK", help: "Back")
                        repeatableIconKey("chevron.up", "UP", help: "Up")
                        iconKey("house", "HOME", help: "Home")
                    }
                    GridRow {
                        repeatableIconKey("chevron.left", "LEFT", help: "Left")
                        Button { client.button("ENTER") } label: {
                            Text("OK")
                                .font(.system(size: 11.5, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 29)
                        }
                        .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "OK", isAccent: true, cornerRadius: 9))
                        .onHover { ui.setHover("OK", $0) }
                        .help("Select / OK")
                        repeatableIconKey("chevron.right", "RIGHT", help: "Right")
                    }
                    GridRow {
                        iconKey("gearshape", "MENU", help: "Settings")
                        repeatableIconKey("chevron.down", "DOWN", help: "Down")
                        iconKey("xmark", "EXIT", help: "Exit")
                    }
                }
                .frame(maxWidth: .infinity)

                // Volume, Media & Force Typing column
                VStack(spacing: 6) {
                    // Volume segmented cluster
                    HStack(spacing: 4) {
                        repeatableIconKey("speaker.minus.fill", "VOLUMEDOWN", help: "Volume Down")
                        Button {
                            client.button("MUTE")
                        } label: {
                            Image(systemName: client.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 29)
                        }
                        .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "MUTE", isAccent: client.isMuted, cornerRadius: 9))
                        .onHover { ui.setHover("MUTE", $0) }
                        .help(client.isMuted ? "Unmute" : "Mute")
                        .accessibilityLabel(client.isMuted ? "Unmute" : "Mute")
                        repeatableIconKey("speaker.plus.fill", "VOLUMEUP", help: "Volume Up")
                    }

                    // Media segmented cluster
                    HStack(spacing: 4) {
                        iconKey("backward.fill", "REWIND", help: "Rewind")
                        iconKey("play.fill", "PLAY", help: "Play")
                        iconKey("pause.fill", "PAUSE", help: "Pause")
                        iconKey("forward.fill", "FASTFORWARD", help: "Fast Forward")
                    }

                    // Clean native macOS switch row
                    HStack(spacing: 6) {
                        Text("Force typing")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                        Spacer()
                        Toggle("", isOn: $ui.forceTyping)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .tint(palette.good)
                    }
                    .padding(.top, 5)
                    .padding(.horizontal, 2)
                }
                .frame(width: 126)
            }

            // Volume slider / AVR fallback & sound output picker
            HStack(spacing: 8) {
                soundOutputMenu

                if client.volume != nil {
                    Slider(value: volumeBinding, in: 0...100, onEditingChanged: { editing in
                        if editing {
                            ui.isDraggingVolume = true
                            ui.volumeDraft = Double(client.volume ?? 0)
                            client.beginVolumeDrag()
                        } else {
                            let final = Int(ui.volumeDraft.rounded())
                            ui.isDraggingVolume = false
                            client.endVolumeDrag(finalLevel: final)
                        }
                    })
                    .tint(palette.accent)
                    .controlSize(.small)
                    .disabled(client.isMuted)
                    Text("\(ui.isDraggingVolume ? Int(ui.volumeDraft.rounded()) : (client.volume ?? 0))")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(client.isMuted ? palette.mutedText : palette.text)
                        .contentTransition(.numericText())
                        .frame(width: 26, alignment: .trailing)
                } else if client.isExternalAudio {
                    Text("AVR / External")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(palette.control))
                    Spacer()
                } else {
                    Text("Volume unavailable")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.mutedText)
                    Spacer()
                }
            }

            // Smooth continuous macOS Slider (no tick marks)
            HStack(spacing: 8) {
                Image(systemName: "computermouse")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.mutedText)
                Slider(value: $ui.sensitivity, in: 0.5...4.0)
                    .tint(palette.accent)
                    .controlSize(.small)
                Text(String(format: "%.1f×", ui.sensitivity))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondaryText)
                    .contentTransition(.numericText())
                    .frame(width: 30, alignment: .trailing)
            }

            moreKeysDrawer
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
    }

    private var moreKeysDrawer: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                ui.showMoreKeys.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                    Text("More Keys")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Image(systemName: ui.showMoreKeys ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if ui.showMoreKeys {
                VStack(spacing: 5) {
                    HStack(spacing: 4) {
                        labeledKey("CC", symbol: "captions.bubble", command: "CC", help: "Closed Captions")
                        labeledKey("SAP", symbol: "speaker.wave.2.bubble", command: "SAP", help: "Audio Track / SAP")
                        labeledKey("Q.Menu", symbol: "slider.horizontal.3", command: "QMENU", help: "Quick Settings")
                        labeledKey("Info", symbol: "info.circle", command: "INFO", help: "Info")
                        labeledKey("Guide", symbol: "list.bullet.rectangle", command: "GUIDE", help: "TV Guide")
                    }

                    HStack(spacing: 4) {
                        labeledKey("CH-", symbol: "chevron.down.square", command: "CHANNELDOWN", help: "Channel Down")
                        labeledKey("CH+", symbol: "chevron.up.square", command: "CHANNELUP", help: "Channel Up")
                        labeledKey("Stop", symbol: "stop.fill", command: "STOP", help: "Stop")
                        labeledKey("FF", symbol: "forward.fill", command: "FASTFORWARD", help: "Fast Forward")
                    }

                    HStack(spacing: 5) {
                        colorKey("RED", color: Color(hex: 0xD94336), help: "Red Key")
                        colorKey("GREEN", color: Color(hex: 0x2E8B57), help: "Green Key")
                        colorKey("YELLOW", color: Color(hex: 0xD4A017), help: "Yellow Key")
                        colorKey("BLUE", color: Color(hex: 0x3A7BD5), help: "Blue Key")

                        Spacer(minLength: 4)

                        Button {
                            client.rebootTV()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Reboot TV")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                        }
                        .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "reboot-tv", cornerRadius: 7))
                        .onHover { ui.setHover("reboot-tv", $0) }
                        .help("Reboot TV (falls back to toast if unsupported)")
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
    private func repeatableIconKey(_ symbol: String, _ command: String, help: String) -> some View {
        let isPressed = ui.repeatingCommand == command
        let isHovered = ui.hoveredID == command
        return Image(systemName: symbol)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(palette.text)
            .frame(maxWidth: .infinity)
            .frame(height: 29)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHovered ? palette.controlHover : palette.control)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(palette.border.opacity(0.65), lineWidth: 0.75)
            )
            .scaleEffect(isPressed ? 0.96 : 1.0)
            .animation(.snappy(duration: 0.14), value: isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if ui.repeatingCommand != command {
                            ui.startRepeat(command: command) {
                                client.button(command)
                            }
                        }
                    }
                    .onEnded { _ in
                        ui.stopRepeat()
                    }
            )
            .onHover { ui.setHover(command, $0) }
            .help("\(help) (hold to repeat)")
            .accessibilityLabel(help)
    }
    private func labeledKey(_ title: String, symbol: String, command: String, help: String) -> some View {
        Button {
            client.button(command)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 24)
        }
        .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "more-\(command)", cornerRadius: 7))
        .onHover { ui.setHover("more-\(command)", $0) }
        .help(help)
        .accessibilityLabel(help)
    }

    private func colorKey(_ command: String, color: Color, help: String) -> some View {
        Button {
            client.button(command)
        } label: {
            Image(systemName: "circle.fill")
                .font(.system(size: 9))
                .foregroundStyle(color)
                .frame(width: 26, height: 24)
        }
        .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "color-\(command)", cornerRadius: 7))
        .onHover { ui.setHover("color-\(command)", $0) }
        .help(help)
        .accessibilityLabel(help)
    }

    private var soundOutputMenu: some View {
        Menu {
            Button("TV Speaker") { client.setSoundOutput("tv_speaker") }
            Button("HDMI ARC") { client.setSoundOutput("external_arc") }
            Button("Optical") { client.setSoundOutput("external_optical") }
            Button("Bluetooth Soundbar") { client.setSoundOutput("bt_soundbar") }
            Button("Headphones") { client.setSoundOutput("headphone") }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: soundOutputSymbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(soundOutputLabel)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(palette.secondaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(palette.control))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Switch TV sound output")
    }

    private func iconKey(_ symbol: String, _ command: String, help: String) -> some View {
        Button {
            client.button(command)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 29)
        }
        .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == command, cornerRadius: 9))
        .onHover { ui.setHover(command, $0) }
        .help(help)
        .accessibilityLabel(help)
    }
}

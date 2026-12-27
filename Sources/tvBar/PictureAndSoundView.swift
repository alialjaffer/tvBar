import SwiftUI

struct PictureAndSoundView: View {
    let client: WebOSClient
    @Bindable var ui: PanelState

    private let palette = TVBarPalette.signature

    private var backlightBinding: Binding<Double> {
        Binding(
            get: { Double(client.backlight ?? 50) },
            set: { client.setBacklight(Int($0.rounded())) }
        )
    }

    private static let pictureModePresets: [(label: String, value: String)] = [
        ("Cinema", "cinema"),
        ("Filmmaker", "filmMaker"),
        ("Game", "game"),
        ("Vivid", "vivid"),
        ("Standard", "normal"),
    ]

    private static let soundModePresets: [(label: String, value: String)] = [
        ("Standard", "standard"),
        ("Cinema", "movie"),
        ("Clear Voice", "news"),
        ("Music", "music"),
        ("Game", "game"),
        ("Sports", "sports"),
        ("AI Sound Pro", "aiSoundPlus"),
    ]

    private var pictureModeDisplayLabel: String? {
        guard let raw = client.pictureMode?.lowercased(), !raw.isEmpty else { return nil }
        if let match = Self.pictureModePresets.first(where: { $0.value.lowercased() == raw }) {
            return match.label
        }
        return raw.prefix(1).uppercased() + raw.dropFirst()
    }

    private var soundModeDisplayLabel: String {
        guard let raw = client.soundMode?.lowercased(), !raw.isEmpty else { return "Default" }
        if let match = Self.soundModePresets.first(where: { $0.value.lowercased() == raw }) {
            return match.label
        }
        return raw.prefix(1).uppercased() + raw.dropFirst()
    }

    var body: some View {
        let isOffline = client.status != .connected

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                ui.showPictureAndSound.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accent)
                    Text("Picture & Sound")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.text)

                    if let modeLabel = pictureModeDisplayLabel {
                        Text(modeLabel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(palette.accent.opacity(0.12)))
                    }

                    Spacer()

                    Image(systemName: ui.showPictureAndSound ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if ui.showPictureAndSound {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(Self.pictureModePresets, id: \.value) { preset in
                                let isActive = client.pictureMode?.lowercased() == preset.value.lowercased()
                                let hoverKey = "pic-\(preset.value)"
                                Button {
                                    client.setPictureMode(preset.value)
                                } label: {
                                    Text(preset.label)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 8.5)
                                        .padding(.vertical, 4.5)
                                }
                                .buttonStyle(TactileKeyButtonStyle(
                                    palette: palette,
                                    isHovered: ui.hoveredID == hoverKey,
                                    isAccent: isActive,
                                    cornerRadius: 8
                                ))
                                .onHover { ui.setHover(hoverKey, $0) }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.mutedText)
                        Slider(value: backlightBinding, in: 0...100)
                            .tint(palette.accent)
                            .controlSize(.small)
                        Text("\(client.backlight ?? 50)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.secondaryText)
                            .contentTransition(.numericText())
                            .frame(width: 26, alignment: .trailing)
                    }
                    .help("OLED Backlight / Brightness")

                    HStack(spacing: 8) {
                        Label("Sound Mode", systemImage: "waveform.circle")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                        Spacer()
                        Menu {
                            ForEach(Self.soundModePresets, id: \.value) { preset in
                                Button(preset.label) {
                                    client.setSoundMode(preset.value)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(soundModeDisplayLabel)
                                    .font(.system(size: 10.5, weight: .semibold))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                            }
                            .foregroundStyle(palette.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(palette.control))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
                .opacity(isOffline ? 0.45 : 1.0)
                .disabled(isOffline)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
    }}

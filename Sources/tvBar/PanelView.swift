import AppKit
import Observation
import SwiftUI

@Observable
@MainActor
final class PanelState {
    var isCaptured = false
    var ipDraft = ""
    var pasteText = ""
    var sensitivity: Double {
        didSet { UserDefaults.standard.set(sensitivity, forKey: "tvbar.sensitivity") }
    }
    var forceTyping = false
    var showConnectionRow = false
    var hoveredID: String?

    init() {
        let saved = UserDefaults.standard.double(forKey: "tvbar.sensitivity")
        self.sensitivity = saved > 0 ? saved : 1.6
    }
}

// MARK: - Tactile macOS Button Styles

private struct TactileKeyButtonStyle: ButtonStyle {
    let palette: TVBarPalette
    let isHovered: Bool
    var isAccent: Bool = false
    var cornerRadius: CGFloat = 9

    private var fillColor: Color {
        if isAccent {
            return isHovered ? palette.accentHover : palette.accent
        }
        return isHovered ? palette.controlHover : palette.control
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isAccent ? palette.accentText : palette.text)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isAccent ? Color.clear : palette.border.opacity(0.65),
                        lineWidth: 0.75
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.snappy(duration: 0.14), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

private struct SubtleFooterButtonStyle: ButtonStyle {
    let color: Color
    let hoverFill: Color
    let isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? hoverFill : Color.clear)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Main Popover

struct PanelView: View {
    @Bindable var client: WebOSClient
    @Bindable var ui: PanelState
    let updates: UpdateModel

    private let palette = TVBarPalette.signature

    private var isTypingMode: Bool {
        client.keyboardFocused || ui.forceTyping
    }

    private var statusColor: Color {
        switch client.status {
        case .connected: return client.pointerReady ? palette.good : palette.warning
        case .connecting, .pairing: return palette.warning
        case .disconnected: return palette.mutedText
        case .error: return palette.critical
        }
    }

    var body: some View {
        VStack(spacing: 11) {
            headerBar

            if ui.showConnectionRow || client.status == .error || client.status == .disconnected {
                connectionRow
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let err = client.errorMessage {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.critical)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            trackpadCard
            textInputBar
            remoteControlsCard

            if updates.isAvailable && updates.activity != .installing {
                updateBanner
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if let msg = updates.message {
                Text(msg)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }

            Divider()
                .overlay(palette.border.opacity(0.8))

            footerBar
        }
        .padding(14)
        .frame(width: 332)
        .background(palette.background)
        .preferredColorScheme(.light)
        .animation(.smooth(duration: 0.18), value: ui.showConnectionRow)
        .animation(.smooth(duration: 0.18), value: updates.isAvailable)
        .animation(.smooth(duration: 0.18), value: updates.message)
        .onAppear {
            if ui.ipDraft.isEmpty {
                ui.ipDraft = client.ip
            }
            client.ensureConnected()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Text("tvBar")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(palette.text)

            Button {
                ui.showConnectionRow.toggle()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(client.status == .connected && client.pointerReady ? client.ip : client.status.label)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(palette.card))
                .overlay(Capsule().strokeBorder(palette.border, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .help("Edit TV IP address")

            Spacer()

            Button {
                client.connect()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "reconnect", cornerRadius: 13))
            .onHover { setHover("reconnect", $0) }
            .help("Reconnect to TV")
        }
    }

    private var connectionRow: some View {
        HStack(spacing: 6) {
            TextField("TV IP address", text: $ui.ipDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(palette.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
                .onSubmit {
                    client.connect(to: ui.ipDraft)
                    ui.showConnectionRow = false
                }

            Button {
                client.connect(to: ui.ipDraft)
                ui.showConnectionRow = false
            } label: {
                Text("Connect")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "connect", isAccent: true, cornerRadius: 8))
            .onHover { setHover("connect", $0) }
        }
    }

    // MARK: - Mouse & Keyboard Capture Pad

    private var trackpadCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(ui.isCaptured ? palette.accent.opacity(0.11) : palette.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            ui.isCaptured ? palette.accent : palette.border,
                            lineWidth: ui.isCaptured ? 1.6 : 0.75
                        )
                )

            CaptureTrackpadView(
                client: client,
                isCaptured: $ui.isCaptured,
                sensitivity: ui.sensitivity,
                forceTyping: ui.forceTyping
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(spacing: 5) {
                Image(systemName: ui.isCaptured ? "cursorarrow.motionlines" : "cursorarrow.click.2")
                    .font(.system(size: 20, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(ui.isCaptured ? palette.accent : palette.secondaryText)
                Text(ui.isCaptured ? "Tracking Mouse & Keyboard" : "Click to track Mouse & Keyboard")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(ui.isCaptured ? "Esc to release · Right-click: Back · ⌘V: Paste" : "Left-click: OK · Right-click: Back · Scroll: Wheel")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.mutedText)
            }
            .allowsHitTesting(false)

            VStack {
                HStack {
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: isTypingMode ? "keyboard" : "cursorarrow")
                            .font(.system(size: 9, weight: .semibold))
                        Text(isTypingMode ? "IME Typing" : "Pointer")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(isTypingMode ? palette.good.opacity(0.15) : palette.control)
                    )
                    .foregroundStyle(isTypingMode ? palette.good : palette.secondaryText)
                }
                Spacer()
            }
            .padding(9)
            .allowsHitTesting(false)
        }
        .frame(height: 144)
        .animation(.snappy(duration: 0.16), value: ui.isCaptured)
    }

    // MARK: - Quick Text Bar

    private var textInputBar: some View {
        HStack(spacing: 6) {
            TextField("Type or paste text to TV...", text: $ui.pasteText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(palette.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 6.5)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
                .onSubmit { sendPasteText() }

            Button(action: sendPasteText) {
                Text("Send")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6.5)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "send", isAccent: true, cornerRadius: 9))
            .onHover { setHover("send", $0) }

            Button { client.sendEnterKey() } label: {
                Image(systemName: "return")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 27)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "enter", cornerRadius: 9))
            .onHover { setHover("enter", $0) }
            .help("Send TV Enter key")
        }
    }

    // MARK: - Remote Controls

    private var remoteControlsCard: some View {
        VStack(spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                // Symmetrical 3x3 D-pad & nav cluster
                Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                    GridRow {
                        iconKey("arrow.uturn.backward", "BACK", help: "Back")
                        iconKey("chevron.up", "UP", help: "Up")
                        iconKey("house", "HOME", help: "Home")
                    }
                    GridRow {
                        iconKey("chevron.left", "LEFT", help: "Left")
                        Button { client.button("ENTER") } label: {
                            Text("OK")
                                .font(.system(size: 11.5, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 29)
                        }
                        .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "OK", isAccent: true, cornerRadius: 9))
                        .onHover { setHover("OK", $0) }
                        .help("Select / OK")
                        iconKey("chevron.right", "RIGHT", help: "Right")
                    }
                    GridRow {
                        iconKey("gearshape", "MENU", help: "Settings")
                        iconKey("chevron.down", "DOWN", help: "Down")
                        iconKey("xmark", "EXIT", help: "Exit")
                    }
                }
                .frame(maxWidth: .infinity)

                // Volume, Media & Force Typing column
                VStack(spacing: 6) {
                    // Volume segmented cluster
                    HStack(spacing: 4) {
                        iconKey("speaker.minus.fill", "VOLUMEDOWN", help: "Volume Down")
                        Button {
                            client.button("MUTE")
                        } label: {
                            Image(systemName: client.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 29)
                        }
                        .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "MUTE", isAccent: client.isMuted, cornerRadius: 9))
                        .onHover { setHover("MUTE", $0) }
                        .help(client.isMuted ? "Unmute" : "Mute")
                        .accessibilityLabel(client.isMuted ? "Unmute" : "Mute")
                        iconKey("speaker.plus.fill", "VOLUMEUP", help: "Volume Up")
                    }

                    // Media segmented cluster
                    HStack(spacing: 4) {
                        iconKey("backward.fill", "REWIND", help: "Rewind")
                        iconKey("play.fill", "PLAY", help: "Play")
                        iconKey("pause.fill", "PAUSE", help: "Pause")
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
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
    }

    // MARK: - Updates Banner & Footer

    private var updateBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(updates.availableVersion.map { "Update available (\($0))" } ?? "Update available")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.text)
                Spacer()
                Button {
                    updates.openChangelog()
                } label: {
                    HStack(spacing: 3) {
                        Text("Changelog")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)
            }

            ForEach(Array(updates.changes.prefix(3).enumerated()), id: \.offset) { _, line in
                Text("• \(line)")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.good.opacity(0.45), lineWidth: 1))
    }

    private var footerBar: some View {
        HStack(spacing: 6) {
            Button {
                client.powerOff()
            } label: {
                Label("Power Off", systemImage: "power")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(SubtleFooterButtonStyle(color: palette.critical, hoverFill: palette.critical.opacity(0.1), isHovered: ui.hoveredID == "power"))
            .onHover { setHover("power", $0) }

            Spacer()

            if updates.activity == .installing {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Updating…")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                }
            } else if updates.isAvailable {
                Button {
                    Task { await updates.update() }
                } label: {
                    Text("Update")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accentText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.good))
                }
                .buttonStyle(.plain)
                .help("Install update and restart tvBar")
            } else {
                Button {
                    Task { await updates.check() }
                } label: {
                    Text(updates.activity == .checking ? "Checking…" : "Check for updates")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(SubtleFooterButtonStyle(color: palette.secondaryText, hoverFill: palette.control, isHovered: ui.hoveredID == "update"))
                .onHover { setHover("update", $0) }
                .disabled(updates.activity == .checking)
            }

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(SubtleFooterButtonStyle(color: palette.mutedText, hoverFill: palette.control, isHovered: ui.hoveredID == "quit"))
            .onHover { setHover("quit", $0) }
            .font(.system(size: 11.5, weight: .medium))
        }
    }

    private func setHover(_ id: String, _ hovering: Bool) {
        if hovering {
            ui.hoveredID = id
        } else if ui.hoveredID == id {
            ui.hoveredID = nil
        }
    }

    private func sendPasteText() {
        guard !ui.pasteText.isEmpty else { return }
        client.insertText(ui.pasteText)
        ui.pasteText = ""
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
        .onHover { setHover(command, $0) }
        .help(help)
        .accessibilityLabel(help)
    }
}

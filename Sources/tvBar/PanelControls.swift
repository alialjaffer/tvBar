import SwiftUI

struct PrivateListeningBanner: View {
    let client: WebOSClient
    @Bindable var privateListening: PrivateListening

    private let palette = TVBarPalette.signature

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "headphones")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(privateListening.isActive ? palette.good : (privateListening.isConnecting ? palette.accent : palette.mutedText))

            Text(privateListening.statusMessage ?? (privateListening.isActive ? "Private Listening active" : "Connecting…"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(privateListening.isActive ? palette.text : palette.secondaryText)
                .lineLimit(2)

            Spacer()

            if privateListening.isActive || privateListening.isConnecting {
                Button("Stop") {
                    privateListening.stop(client: client)
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.critical)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.card))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(privateListening.isActive ? palette.good.opacity(0.6) : palette.border, lineWidth: 0.75)
        )
    }}

struct SleepTimerMenu: View {
    let client: WebOSClient
    @Bindable var sleepTimer: SleepTimer

    private let palette = TVBarPalette.signature

    var body: some View {
        Menu {
            Button("15m") { sleepTimer.start(minutes: 15, client: client) }
            Button("30m") { sleepTimer.start(minutes: 30, client: client) }
            Button("60m") { sleepTimer.start(minutes: 60, client: client) }
            Button("90m") { sleepTimer.start(minutes: 90, client: client) }
            if sleepTimer.isActive {
                Divider()
                Button("Cancel") { sleepTimer.cancel() }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "timer")
                    .font(.system(size: 10.5, weight: .semibold))
                if sleepTimer.isActive {
                    Text(sleepTimer.formattedRemaining)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .contentTransition(.numericText())
                }
            }
            .foregroundStyle(sleepTimer.isActive ? palette.accentText : palette.secondaryText)
            .padding(.horizontal, sleepTimer.isActive ? 8 : 6)
            .frame(height: 26)
            .background(
                Capsule().fill(sleepTimer.isActive ? palette.accent : palette.control)
            )
            .overlay(
                Capsule().strokeBorder(sleepTimer.isActive ? Color.clear : palette.border.opacity(0.65), lineWidth: 0.75)
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(sleepTimer.isActive ? "Sleep Timer active (\(sleepTimer.formattedRemaining))" : "Set TV Sleep Timer")
        .accessibilityLabel("Sleep Timer")
    }}

struct PowerOffHoldControl: View {
    let client: WebOSClient
    @Bindable var ui: PanelState

    private let palette = TVBarPalette.signature

    var body: some View {
        let isHovered = ui.hoveredID == "power"
        let labelText: String = {
            if client.isTurningOff { return "Turning off…" }
            if ui.isHoldingPowerOff { return "Hold…" }
            if let hint = ui.powerHoldHint { return hint }
            return "Power Off"
        }()

        return Label(labelText, systemImage: "power")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(palette.critical)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isHovered || ui.isHoldingPowerOff ? palette.critical.opacity(0.1) : Color.clear)
                        if ui.powerHoldProgress > 0 {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(palette.critical.opacity(0.24))
                                .frame(width: geo.size.width * ui.powerHoldProgress)
                        }
                    }
                }
            )
            .scaleEffect(ui.isHoldingPowerOff ? 0.97 : 1.0)
            .animation(.snappy(duration: 0.12), value: ui.isHoldingPowerOff)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !client.isTurningOff else { return }
                        if !ui.isHoldingPowerOff {
                            ui.startPowerHold {
                                client.powerOff()
                            }
                        }
                    }
                    .onEnded { _ in
                        ui.endPowerHold()
                    }
            )
            .onHover { ui.setHover("power", $0) }
            .opacity(client.isTurningOff ? 0.55 : 1.0)
            .help("Press and hold (~0.9s) to power off TV")
            .accessibilityLabel("Power Off (press and hold)")
    }}

import AppKit
import Observation
import SwiftUI

@Observable
@MainActor
final class PanelState {
    var isCaptured = false
    var ipDraft = ""
    var pinDraft = ""
    var macDraft = ""
    var pasteText = ""
    var sensitivity: Double {
        didSet { UserDefaults.standard.set(sensitivity, forKey: "tvbar.sensitivity") }
    }
    var forceTyping = false
    var showConnectionRow = false
    var showAppsAndInputs = false
    var showMoreKeys = false
    var showPictureAndSound = false
    var showCommandPalette = false
    var commandQuery = ""
    var hoveredID: String?
    var wolMessage: String?

    var repeatingCommand: String?
    var isHoldingPowerOff = false
    var powerHoldProgress: Double = 0
    var powerHoldHint: String?

    @ObservationIgnored private var repeatTask: Task<Void, Never>?
    @ObservationIgnored private var powerHoldTask: Task<Void, Never>?
    @ObservationIgnored private var powerHintTask: Task<Void, Never>?

    init() {
        let saved = UserDefaults.standard.double(forKey: "tvbar.sensitivity")
        self.sensitivity = saved > 0 ? saved : 1.6
    }

    func startRepeat(command: String, action: @escaping @MainActor () -> Void) {
        guard repeatingCommand != command else { return }
        stopRepeat()
        repeatingCommand = command
        action()
        repeatTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(360))
            while !Task.isCancelled, let self, self.repeatingCommand == command {
                action()
                try? await Task.sleep(for: .milliseconds(95))
            }
        }
    }

    func stopRepeat() {
        repeatTask?.cancel()
        repeatTask = nil
        repeatingCommand = nil
    }

    func startPowerHold(onTrigger: @escaping @MainActor () -> Void) {
        guard !isHoldingPowerOff else { return }
        powerHoldTask?.cancel()
        powerHintTask?.cancel()
        powerHintTask = nil
        powerHoldHint = nil
        isHoldingPowerOff = true
        powerHoldProgress = 0

        let duration = 0.9
        let step = 0.03
        powerHoldTask = Task { @MainActor [weak self] in
            var elapsed = 0.0
            while !Task.isCancelled, let self, self.isHoldingPowerOff {
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled, self.isHoldingPowerOff else { return }
                elapsed += step
                self.powerHoldProgress = min(1.0, elapsed / duration)
                if elapsed >= duration {
                    self.isHoldingPowerOff = false
                    self.powerHoldProgress = 0
                    self.powerHoldTask = nil
                    onTrigger()
                    return
                }
            }
        }
    }

    func endPowerHold() {
        guard isHoldingPowerOff else { return }
        powerHoldTask?.cancel()
        powerHoldTask = nil
        isHoldingPowerOff = false
        powerHoldProgress = 0
        powerHoldHint = "Hold ~1s"
        powerHintTask?.cancel()
        powerHintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled, let self else { return }
            self.powerHoldHint = nil
            self.powerHintTask = nil
        }
    }

    func cancelPowerHold() {
        powerHoldTask?.cancel()
        powerHoldTask = nil
        isHoldingPowerOff = false
        powerHoldProgress = 0
    }

    func cancelAllHolds() {
        stopRepeat()
        cancelPowerHold()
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
    @Bindable var savedTVs: SavedTVStore
    @Bindable var discovery: TVDiscovery
    @Bindable var voice: VoiceController
    @Bindable var powerSync: PowerSync
    @Bindable var appIcons: AppIconCache
    @Bindable var favorites: FavoriteAppsStore
    @Bindable var sleepTimer: SleepTimer
    @Bindable var privateListening: PrivateListening
    @Bindable var sceneStore: SceneStore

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

    private var currentSavedTV: SavedTV? {
        savedTVs.savedTV(forIP: client.ip)
    }

    private var currentMacInputId: String? {
        guard let id = currentSavedTV?.macInputId, !id.isEmpty else { return nil }
        return id
    }

    private var volumeBinding: Binding<Double> {
        Binding(
            get: { Double(client.volume ?? 0) },
            set: { client.setVolume(Int($0.rounded())) }
        )
    }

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

    private var soundOutputSymbol: String {
        let out = (client.soundOutput ?? "").lowercased()
        if out.contains("headphone") { return "headphones" }
        if out.contains("arc") || out.contains("optical") || out.contains("bt") || out.contains("external") || out.contains("soundbar") {
            return "hifispeaker"
        }
        return "speaker.wave.2"
    }

    private var soundOutputLabel: String {
        let out = (client.soundOutput ?? "").lowercased()
        switch out {
        case "tv_speaker": return "TV"
        case "external_arc": return "ARC"
        case "external_optical": return "Optical"
        case "bt_soundbar": return "BT"
        case "headphone": return "HP"
        default: return "Audio"
        }
    }

    private var currentHeaderTitle: String {
        if client.status == .connected && client.pointerReady {
            return currentSavedTV?.name ?? client.ip
        }
        return client.status.label
    }

    private var activeForegroundLabel: String? {
        guard let fg = client.foregroundAppId else { return nil }
        if let app = client.apps.first(where: { $0.id == fg }) {
            return app.title
        }
        if let input = client.inputs.first(where: { $0.appId == fg }) {
            return input.label
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 11) {
            headerBar

            if ui.showConnectionRow || client.status == .error || client.status == .disconnected {
                connectionPanel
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
            if voice.isListening || !voice.transcript.isEmpty || voice.statusMessage != nil {
                voiceStatusBanner
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if privateListening.isActive || privateListening.isConnecting || privateListening.statusMessage != nil {
                privateListeningBanner
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            remoteControlsCard
            scenesStrip
            pictureAndSoundCard
            appsAndInputsCard

            if updates.isAvailable && updates.activity != .installing {
                updateBanner
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if let msg = ui.wolMessage {
                VStack(alignment: .leading, spacing: 2) {
                    Text(msg)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(msg.hasPrefix("Failed") ? palette.critical : palette.good)
                    Text("Enable Mobile TV On in TV Settings if Wake fails")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.mutedText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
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
        .frame(width: 340)
        .background(palette.background)
        .overlay {
            if ui.showCommandPalette {
                commandPaletteOverlay
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.light)
        .animation(.smooth(duration: 0.18), value: ui.showConnectionRow)
        .animation(.smooth(duration: 0.18), value: ui.showAppsAndInputs)
        .animation(.smooth(duration: 0.18), value: ui.showMoreKeys)
        .animation(.smooth(duration: 0.18), value: ui.showPictureAndSound)
        .animation(.smooth(duration: 0.15), value: ui.showCommandPalette)
        .animation(.smooth(duration: 0.18), value: client.isAwaitingPin)
        .animation(.smooth(duration: 0.18), value: powerSync.isEnabled)
        .animation(.smooth(duration: 0.18), value: ui.wolMessage)
        .animation(.smooth(duration: 0.18), value: voice.isListening)
        .animation(.smooth(duration: 0.18), value: voice.statusMessage)
        .animation(.smooth(duration: 0.18), value: privateListening.isActive)
        .animation(.smooth(duration: 0.18), value: privateListening.isConnecting)
        .animation(.smooth(duration: 0.18), value: privateListening.statusMessage)
        .animation(.smooth(duration: 0.18), value: updates.isAvailable)
        .animation(.smooth(duration: 0.18), value: updates.message)
        .onAppear {
            if ui.ipDraft.isEmpty {
                ui.ipDraft = client.ip
            }
            if ui.macDraft.isEmpty, let mac = currentSavedTV?.macAddress {
                ui.macDraft = mac
            }
            client.ensureConnected()
            if client.status == .connected {
                recordConnectionAndLookupMAC(ip: client.ip)
            }
        }
        .onChange(of: client.status) { _, newStatus in
            if newStatus == .connected {
                ui.wolMessage = nil
                ui.pinDraft = ""
                recordConnectionAndLookupMAC(ip: client.ip)
            }
        }
        .onChange(of: client.ip) { _, newIP in
            ui.macDraft = savedTVs.savedTV(forIP: newIP)?.macAddress ?? ""
        }
        .onDisappear {
            ui.cancelAllHolds()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            ui.cancelAllHolds()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            ui.cancelAllHolds()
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
            .help("Saved TVs and scan · ⌘⇧T to toggle tvBar")

            Spacer()

            sleepTimerMenu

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
            .onHover { setHover("private-listening", $0) }
            .disabled(client.status != .connected && !privateListening.isActive && !privateListening.isConnecting)
            .help(privateListening.isActive ? "Stop Private Listening (TV audio on Mac)" : "Stream TV audio to Mac headphones (Private Listening)")
            .accessibilityLabel(privateListening.isActive ? "Stop Private Listening" : "Start Private Listening")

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

    // MARK: - Saved TVs, SSDP Scan & Manual IP Panel

    private var connectionPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !savedTVs.savedTVs.isEmpty {
                VStack(spacing: 4) {
                    ForEach(savedTVs.savedTVs) { tv in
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
                .onHover { setHover("scan", $0) }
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
                .onHover { setHover("connect", $0) }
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
                .onHover { setHover("pair-pin", $0) }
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
                    .onHover { setHover("submit-pin", $0) }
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
                    .onHover { setHover("save-mac", $0) }
                    .help("Save MAC address for Wake-on-LAN")
                }
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
    }

    private func savedTVRow(_ tv: SavedTV) -> some View {
        let isActive = tv.ip == client.ip
        let hoverKey = "saved-\(tv.id)"

        return HStack(spacing: 6) {
            Button {
                connectSavedTV(ip: tv.ip, name: tv.name)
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
                        HStack(spacing: 5) {
                            Text(tv.ip)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(palette.mutedText)
                            if tv.macAddress != nil {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 8.5))
                                    .foregroundStyle(palette.good)
                                    .help("Wake-on-LAN ready")
                            }
                        }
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
            .onHover { setHover(hoverKey, $0) }

            Button {
                savedTVs.remove(id: tv.id)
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
            .onHover { setHover("rm-\(tv.id)", $0) }
            .help("Remove saved TV")
        }
    }

    private func discoveredTVRow(_ tv: DiscoveredTV) -> some View {
        let hoverKey = "disc-\(tv.id)"
        return Button {
            connectSavedTV(ip: tv.ip, name: tv.name, uuid: tv.uuid)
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
        .onHover { setHover(hoverKey, $0) }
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

            Button(action: sendURLToTV) {
                Image(systemName: "link")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 27)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "link", cornerRadius: 9))
            .onHover { setHover("link", $0) }
            .help("Open URL from text box or clipboard on TV (supports YouTube links)")
            .accessibilityLabel("Open URL on TV")

            Button { client.sendEnterKey() } label: {
                Image(systemName: "return")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 27)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "enter", cornerRadius: 9))
            .onHover { setHover("enter", $0) }
            .help("Send TV Enter key")

            Button {
                voice.toggleListening(client: client)
            } label: {
                Image(systemName: voice.isListening ? "waveform" : "mic.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 27)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "voice", isAccent: voice.isListening, cornerRadius: 9))
            .onHover { setHover("voice", $0) }
            .help(voice.isListening ? "Stop listening" : "Voice command or dictation (on-device)")
            .accessibilityLabel(voice.isListening ? "Stop listening" : "Voice command or dictation")
        }
    }

    private var privateListeningBanner: some View {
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
    }

    private var voiceStatusBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: voice.isListening ? "waveform" : "mic")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(voice.isListening ? palette.accent : palette.mutedText)

            Text(voice.transcript.isEmpty ? (voice.statusMessage ?? "Listening…") : voice.transcript)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(voice.transcript.isEmpty ? palette.secondaryText : palette.text)
                .lineLimit(2)

            Spacer()

            if voice.isListening {
                Button("Stop") {
                    voice.stop(commitTo: client)
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.card))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(voice.isListening ? palette.accent.opacity(0.6) : palette.border, lineWidth: 0.75)
        )
    }

    // MARK: - Remote Controls

    private var remoteControlsCard: some View {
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
                        .onHover { setHover("OK", $0) }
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
                        .onHover { setHover("MUTE", $0) }
                        .help(client.isMuted ? "Unmute" : "Mute")
                        .accessibilityLabel(client.isMuted ? "Unmute" : "Mute")
                        repeatableIconKey("speaker.plus.fill", "VOLUMEUP", help: "Volume Up")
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

            // Volume slider / AVR fallback & sound output picker
            HStack(spacing: 8) {
                soundOutputMenu

                if client.volume != nil {
                    Slider(value: volumeBinding, in: 0...100)
                        .tint(palette.accent)
                        .controlSize(.small)
                        .disabled(client.isMuted)
                    Text("\(client.volume ?? 0)")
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

            // Sleep sync row + safety guards
            VStack(spacing: 5) {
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

    // MARK: - Scenes & Command Palette

    private var scenesStrip: some View {
        let isOffline = client.status != .connected

        return HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(sceneStore.scenes) { scene in
                        let isRunning = sceneStore.runningSceneId == scene.id
                        let hoverKey = "scene-\(scene.id)"
                        Button {
                            sceneStore.run(scene, client: client)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: scene.symbol)
                                    .font(.system(size: 10, weight: .semibold))
                                Text(scene.name)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 5)
                        }
                        .buttonStyle(TactileKeyButtonStyle(
                            palette: palette,
                            isHovered: ui.hoveredID == hoverKey,
                            isAccent: isRunning,
                            cornerRadius: 8
                        ))
                        .onHover { setHover(hoverKey, $0) }
                        .help(scene.steps.map(\.summary).joined(separator: " · "))
                    }
                }
            }
            .opacity(isOffline ? 0.45 : 1.0)
            .disabled(isOffline)

            Button {
                ui.commandQuery = ""
                ui.showCommandPalette.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("⌘K")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
            }
            .buttonStyle(TactileKeyButtonStyle(
                palette: palette,
                isHovered: ui.hoveredID == "cmd-palette",
                isAccent: ui.showCommandPalette,
                cornerRadius: 8
            ))
            .onHover { setHover("cmd-palette", $0) }
            .keyboardShortcut("k", modifiers: .command)
            .help("Open Command Palette (⌘K)")
            .accessibilityLabel("Command Palette")
        }
    }

    private var allCommandActions: [CommandAction] {
        var items: [CommandAction] = [
            CommandAction(
                id: "act.mute",
                title: client.isMuted ? "Unmute TV" : "Mute TV",
                subtitle: "Audio",
                symbol: client.isMuted ? "speaker.wave.2.fill" : "speaker.slash.fill"
            ) {
                client.button("MUTE")
            },
            CommandAction(
                id: "act.screen",
                title: client.isScreenOff ? "Turn Screen On" : "Turn Screen Off",
                subtitle: "OLED Blanking",
                symbol: client.isScreenOff ? "sun.max.fill" : "moon.zzz.fill"
            ) {
                client.toggleScreen()
            },
            CommandAction(
                id: "act.private-listening",
                title: privateListening.isActive ? "Stop Private Listening" : "Start Private Listening",
                subtitle: "Stream TV audio to Mac",
                symbol: "headphones"
            ) {
                privateListening.toggle(client: client)
            },
            CommandAction(
                id: "act.sleep-30",
                title: sleepTimer.isActive ? "Cancel Sleep Timer" : "Sleep Timer 30m",
                subtitle: "Timer",
                symbol: "timer"
            ) {
                if sleepTimer.isActive {
                    sleepTimer.cancel()
                } else {
                    sleepTimer.start(minutes: 30, client: client)
                }
            },
            CommandAction(
                id: "act.reboot",
                title: "Reboot TV",
                subtitle: "System",
                symbol: "arrow.triangle.2.circlepath"
            ) {
                client.rebootTV()
            },
            CommandAction(
                id: "act.poweroff",
                title: "Power Off TV",
                subtitle: "System",
                symbol: "power"
            ) {
                client.powerOff()
            },
        ]

        for scene in sceneStore.scenes {
            items.append(
                CommandAction(
                    id: "scene.\(scene.id)",
                    title: scene.name,
                    subtitle: "Scene · \(scene.steps.map(\.summary).joined(separator: ", "))",
                    symbol: scene.symbol
                ) {
                    sceneStore.run(scene, client: client)
                }
            )
        }

        for input in client.inputs {
            items.append(
                CommandAction(
                    id: "input.\(input.id)",
                    title: input.label,
                    subtitle: "HDMI Input",
                    symbol: "cable.connector"
                ) {
                    client.switchInput(input.id)
                }
            )
        }

        for app in client.apps {
            items.append(
                CommandAction(
                    id: "app.\(app.id)",
                    title: app.title,
                    subtitle: "TV App",
                    symbol: "square.grid.2x2"
                ) {
                    client.launchApp(app.id)
                }
            )
        }

        return items
    }

    private var filteredCommandActions: [CommandAction] {
        let q = ui.commandQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allCommandActions }
        return allCommandActions.filter { action in
            action.title.lowercased().contains(q) || action.subtitle.lowercased().contains(q)
        }
    }

    private var commandPaletteOverlay: some View {
        let matches = filteredCommandActions

        return ZStack(alignment: .top) {
            palette.text.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture {
                    ui.showCommandPalette = false
                }

            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accent)
                    TextField("Search actions, scenes, apps, inputs…", text: $ui.commandQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text)
                        .onSubmit {
                            if let first = matches.first {
                                first.run()
                                ui.showCommandPalette = false
                            }
                        }
                    Button {
                        ui.showCommandPalette = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.mutedText)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.background))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.accent.opacity(0.55), lineWidth: 1))

                if matches.isEmpty {
                    Text("No matching commands")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.mutedText)
                        .padding(.vertical, 12)
                } else {
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(matches.prefix(12)) { action in
                                let hoverKey = "cmd-\(action.id)"
                                Button {
                                    action.run()
                                    ui.showCommandPalette = false
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: action.symbol)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                            .frame(width: 16)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(action.title)
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(palette.text)
                                                .lineLimit(1)
                                            Text(action.subtitle)
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(palette.mutedText)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(ui.hoveredID == hoverKey ? palette.controlHover : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .onHover { setHover(hoverKey, $0) }
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.14), radius: 14, y: 6)
            .padding(.horizontal, 12)
            .padding(.top, 46)
        }
    }

    // MARK: - Picture & Sound Presets

    private var pictureAndSoundCard: some View {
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
                                .onHover { setHover(hoverKey, $0) }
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
    }

    // MARK: - Apps & Inputs

    private var appsAndInputsCard: some View {
        let isOffline = client.status != .connected
        let orderedApps = favorites.ordered(client.apps)

        return VStack(alignment: .leading, spacing: 8) {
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
                    .onHover { setHover("mac-input", $0) }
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
                                            .onHover { setHover(hoverKey, $0) }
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
                                            let isPinned = favorites.isPinned(app.id)
                                            let hoverKey = "app-\(app.id)"
                                            Button {
                                                client.launchApp(app.id)
                                            } label: {
                                                HStack(spacing: 5) {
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
                                            .onHover { setHover(hoverKey, $0) }
                                            .contextMenu {
                                                Button(isPinned ? "Unpin Favorite" : "Pin to Front") {
                                                    favorites.togglePin(app.id)
                                                }
                                            }
                                            .help("Launch \(app.title) · Right-click to pin")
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

            if updates.isHomebrew {
                Text(UpdateModel.homebrewCommand)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.text)
                    .textSelection(.enabled)
                Text("Run this in Terminal, then quit and reopen tvBar.")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.good.opacity(0.45), lineWidth: 1))
    }

    private var footerBar: some View {
        HStack(spacing: 6) {
            if let mac = currentSavedTV?.macAddress, client.status != .connected {
                Button {
                    wakeTV(mac: mac)
                } label: {
                    Label("Wake TV", systemImage: "bolt.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(SubtleFooterButtonStyle(color: palette.good, hoverFill: palette.good.opacity(0.12), isHovered: ui.hoveredID == "wake"))
                .onHover { setHover("wake", $0) }
                .help("Send Wake-on-LAN packet to TV")
            } else {
                powerOffHoldControl

                Button {
                    client.toggleScreen()
                } label: {
                    Image(systemName: client.isScreenOff ? "sun.max.fill" : "moon.zzz.fill")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(SubtleFooterButtonStyle(color: client.isScreenOff ? palette.accent : palette.secondaryText, hoverFill: palette.control, isHovered: ui.hoveredID == "screen-off"))
                .onHover { setHover("screen-off", $0) }
                .disabled(client.status != .connected || client.isTurningOff)
                .help(client.isScreenOff ? "Turn TV screen back on" : "Turn TV screen off (OLED blanking)")
                .accessibilityLabel(client.isScreenOff ? "Turn screen on" : "Turn screen off")
            }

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
                    Text(updates.isHomebrew ? "Copy command" : "Update")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accentText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.good))
                }
                .buttonStyle(.plain)
                .help(updates.isHomebrew ? "Copy \(UpdateModel.homebrewCommand)" : "Install update and restart tvBar")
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

    // MARK: - Actions

    private func connectManualIP() {
        let trimmed = ui.ipDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !savedTVs.savedTVs.contains(where: { $0.ip == trimmed }) {
            savedTVs.upsert(name: "LG TV (\(trimmed))", ip: trimmed)
        }
        client.connect(to: trimmed)
        ui.showConnectionRow = false
    }

    private func connectSavedTV(ip: String, name: String, uuid: String? = nil) {
        ui.ipDraft = ip
        savedTVs.upsert(name: name, ip: ip, uuid: uuid)
        client.connect(to: ip)
        ui.showConnectionRow = false
    }

    private func submitPairingPIN() {
        let trimmed = ui.pinDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        client.submitPIN(trimmed)
        ui.pinDraft = ""
    }

    private func saveManualMAC() {
        let trimmed = ui.macDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        savedTVs.updateMAC(trimmed, forIP: client.ip)
    }

    private func recordConnectionAndLookupMAC(ip: String) {
        guard !ip.isEmpty else { return }
        savedTVs.markConnected(ip: ip)
        Task {
            if let mac = await WakeOnLAN.lookupMAC(forIP: ip) {
                savedTVs.updateMAC(mac, forIP: ip)
                if ui.macDraft.isEmpty {
                    ui.macDraft = mac
                }
            }
        }
    }

    private func wakeTV(mac: String) {
        let sent = WakeOnLAN.send(macAddress: mac, ip: client.ip)
        ui.wolMessage = sent ? "Wake packet sent — connecting…" : "Failed to send Wake-on-LAN packet."
        if sent {
            Task {
                try? await Task.sleep(for: .seconds(2))
                client.connect()
            }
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

    private func sendURLToTV() {
        let draft = ui.pasteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if looksLikeURL(draft) {
            client.openURL(draft)
            ui.pasteText = ""
            return
        }
        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !clip.isEmpty {
            client.openURL(clip)
        }
    }

    private func looksLikeURL(_ s: String) -> Bool {
        let lower = s.lowercased()
        return lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("www.")
            || lower.contains("youtube.com/")
            || lower.contains("youtu.be/")
    }

    private var sleepTimerMenu: some View {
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
                        .onHover { setHover("reboot-tv", $0) }
                        .help("Reboot TV (falls back to toast if unsupported)")
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var powerOffHoldControl: some View {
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
            .onHover { setHover("power", $0) }
            .opacity(client.isTurningOff ? 0.55 : 1.0)
            .help("Press and hold (~0.9s) to power off TV")
            .accessibilityLabel("Power Off (press and hold)")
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
            .onHover { setHover(command, $0) }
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
        .onHover { setHover("more-\(command)", $0) }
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
        .onHover { setHover("color-\(command)", $0) }
        .help(help)
        .accessibilityLabel(help)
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

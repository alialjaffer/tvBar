import AppKit
import Observation
import ServiceManagement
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
    var showSettings = false
    var showMoreKeys = false
    var showPictureAndSound = false
    var showCommandPalette = false
    var commandQuery = ""
    var hoveredID: String?
    var wolMessage: String?

    // Volume slider drag state
    var isDraggingVolume = false
    var volumeDraft: Double = 0

    // URL validation / toast feedback
    var urlFeedback: String?
    var urlFeedbackIsError = false
    private var urlFeedbackTask: Task<Void, Never>?

    // Launch at Login
    var launchAtLogin = false
    var launchAtLoginError: String?

    // Saved TV rename / first-run discovery
    var renamingTVID: String?
    var renameDraft = ""
    var didTriggerFirstRunDiscovery = false

    // Settings / Hotkey recording (avoid @State macro — CLT lacks SwiftUIMacros)
    var recordingHotkeyAction: HotkeyAction?
    var hotkeyEventMonitor: Any?

    // Debug logging (backed by DiagnosticsLog)
    var debugLoggingEnabled: Bool = DiagnosticsLog.isEnabled {
        didSet {
            DiagnosticsLog.isEnabled = debugLoggingEnabled
        }
    }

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
        self.launchAtLogin = SMAppService.mainApp.status == .enabled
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

    func setHover(_ id: String, _ hovering: Bool) {
        if hovering {
            hoveredID = id
        } else if hoveredID == id {
            hoveredID = nil
        }
    }

    func refreshLaunchAtLogin() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            launchAtLoginError = error.localizedDescription
        }
    }

    func showURLFeedback(_ message: String, isError: Bool) {
        urlFeedbackTask?.cancel()
        urlFeedback = message
        urlFeedbackIsError = isError
        urlFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            self.urlFeedback = nil
        }
    }
}

// MARK: - Tactile macOS Button Styles

struct TactileKeyButtonStyle: ButtonStyle {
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

struct SubtleFooterButtonStyle: ButtonStyle {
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
    @Bindable var hotkey: GlobalHotkey
    @Bindable var localControl: LocalControlServer

    private let palette = TVBarPalette.signature

    private var isTypingMode: Bool {
        client.keyboardFocused || ui.forceTyping
    }

    private var currentSavedTV: SavedTV? {
        savedTVs.savedTV(forIP: client.ip)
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
            HeaderBarView(
                client: client,
                ui: ui,
                savedTVs: savedTVs,
                sleepTimer: sleepTimer,
                privateListening: privateListening
            )

            if ui.showConnectionRow || client.status == .error || client.status == .disconnected {
                ConnectionPanelView(
                    client: client,
                    ui: ui,
                    savedTVs: savedTVs,
                    discovery: discovery,
                    activeForegroundLabel: activeForegroundLabel,
                    soundOutputLabel: soundOutputLabel,
                    connectManualIP: connectManualIP,
                    connectSavedTV: { connectSavedTV(ip: $0, name: $1, macAddress: $2, uuid: $3) },
                    submitPairingPIN: submitPairingPIN,
                    saveManualMAC: saveManualMAC
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if ui.showSettings {
                SettingsPopoverView(client: client, ui: ui, powerSync: powerSync, hotkey: hotkey, localControl: localControl)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let mismatch = client.identityMismatch {
                identityMismatchBanner(mismatch)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if let err = client.errorMessage {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.critical)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            trackpadCard
            textInputBar
            if let feedback = ui.urlFeedback {
                Text(feedback)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(ui.urlFeedbackIsError ? palette.critical : palette.good)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            if voice.isListening || !voice.transcript.isEmpty || voice.statusMessage != nil {
                voiceStatusBanner
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if privateListening.isActive || privateListening.isConnecting || privateListening.statusMessage != nil {
                PrivateListeningBanner(client: client, privateListening: privateListening)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            RemoteControlsView(
                client: client,
                ui: ui,
                soundOutputSymbol: soundOutputSymbol,
                soundOutputLabel: soundOutputLabel
            )

            ScenesStripView(client: client, ui: ui, sceneStore: sceneStore)

            PictureAndSoundView(client: client, ui: ui)

            AppsAndInputsView(
                client: client,
                ui: ui,
                savedTVs: savedTVs,
                appIcons: appIcons,
                favorites: favorites,
                activeForegroundLabel: activeForegroundLabel
            )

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
                CommandPaletteView(
                    client: client,
                    ui: ui,
                    sceneStore: sceneStore,
                    sleepTimer: sleepTimer,
                    privateListening: privateListening
                )
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.light)
        .animation(.smooth(duration: 0.18), value: ui.showConnectionRow)
        .animation(.smooth(duration: 0.18), value: ui.showSettings)
        .animation(.smooth(duration: 0.18), value: ui.showAppsAndInputs)
        .animation(.smooth(duration: 0.18), value: ui.showMoreKeys)
        .animation(.smooth(duration: 0.18), value: ui.showPictureAndSound)
        .animation(.smooth(duration: 0.15), value: ui.showCommandPalette)
        .animation(.smooth(duration: 0.18), value: privateListening.isActive)
        .animation(.smooth(duration: 0.18), value: privateListening.isConnecting)
        .animation(.smooth(duration: 0.18), value: privateListening.statusMessage)
        .animation(.smooth(duration: 0.18), value: client.isAwaitingPin)
        .animation(.smooth(duration: 0.18), value: powerSync.isEnabled)
        .animation(.smooth(duration: 0.18), value: ui.wolMessage)
        .animation(.smooth(duration: 0.18), value: voice.isListening)
        .animation(.smooth(duration: 0.18), value: voice.statusMessage)
        .animation(.smooth(duration: 0.18), value: updates.isAvailable)
        .animation(.smooth(duration: 0.18), value: updates.message)
        .animation(.smooth(duration: 0.18), value: ui.urlFeedback)
        .animation(.smooth(duration: 0.18), value: client.identityMismatch)
        .onAppear {
            let store = savedTVs
            client.expectedFingerprintForIP = { ip in
                store.savedTV(forIP: ip)?.tlsCertFingerprint
            }
            client.onFingerprintObserved = { ip, fp in
                store.updateFingerprint(forIP: ip, fingerprint: fp)
            }
            client.onForgetIdentity = { ip in
                if let tv = store.savedTV(forIP: ip) {
                    store.clearIdentity(id: tv.id)
                }
            }
            ui.refreshLaunchAtLogin()
            ui.debugLoggingEnabled = DiagnosticsLog.isEnabled
            if ui.ipDraft.isEmpty {
                ui.ipDraft = client.ip
            }
            if ui.macDraft.isEmpty, let mac = currentSavedTV?.macAddress {
                ui.macDraft = mac
            }
            if savedTVs.savedTVs.isEmpty && !ui.didTriggerFirstRunDiscovery {
                ui.didTriggerFirstRunDiscovery = true
                ui.showConnectionRow = true
                discovery.scan()
            } else {
                client.ensureConnected()
                if client.status == .connected {
                    recordConnectionAndLookupMAC(ip: client.ip)
                }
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

    private func identityMismatchBanner(_ mismatch: WebOSClient.IdentityMismatch) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.critical)
                Text("TV identity changed at \(mismatch.ip)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.text)
            }
            Text("Expected \(mismatch.expectedFingerprint.prefix(12))… · Got \(mismatch.observedFingerprint.prefix(12))…")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)
            HStack(spacing: 6) {
                Button("Trust & Re-pair") {
                    client.trustMismatchAndRepair()
                }
                .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "trust-mismatch", isAccent: true, cornerRadius: 7))
                .onHover { ui.setHover("trust-mismatch", $0) }
                .font(.system(size: 10.5, weight: .semibold))

                Button("Cancel") {
                    client.cancelMismatch()
                }
                .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "cancel-mismatch", cornerRadius: 7))
                .onHover { ui.setHover("cancel-mismatch", $0) }
                .font(.system(size: 10.5, weight: .semibold))
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.critical.opacity(0.65), lineWidth: 1))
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
            .onHover { ui.setHover("send", $0) }

            Button(action: sendURLToTV) {
                Image(systemName: "link")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 27)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "link", cornerRadius: 9))
            .onHover { ui.setHover("link", $0) }
            .help("Open URL from text box or clipboard on TV (supports YouTube links)")
            .accessibilityLabel("Open URL on TV")

            Button { client.sendEnterKey() } label: {
                Image(systemName: "return")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 27)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "enter", cornerRadius: 9))
            .onHover { ui.setHover("enter", $0) }
            .help("Send TV Enter key")

            Button {
                voice.toggleListening(client: client)
            } label: {
                Image(systemName: voice.isListening ? "waveform" : "mic.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 27)
            }
            .buttonStyle(TactileKeyButtonStyle(palette: palette, isHovered: ui.hoveredID == "voice", isAccent: voice.isListening, cornerRadius: 9))
            .onHover { ui.setHover("voice", $0) }
            .help(voice.isListening ? "Stop listening" : "Voice command or dictation (on-device)")
            .accessibilityLabel(voice.isListening ? "Stop listening" : "Voice command or dictation")
        }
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
                .onHover { ui.setHover("wake", $0) }
                .help("Send Wake-on-LAN packet to TV")
            } else {
                PowerOffHoldControl(client: client, ui: ui)

                Button {
                    client.toggleScreen()
                } label: {
                    Image(systemName: client.isScreenOff ? "sun.max.fill" : "moon.zzz.fill")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(SubtleFooterButtonStyle(color: client.isScreenOff ? palette.accent : palette.secondaryText, hoverFill: palette.control, isHovered: ui.hoveredID == "screen-off"))
                .onHover { ui.setHover("screen-off", $0) }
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
                .onHover { ui.setHover("update", $0) }
                .disabled(updates.activity == .checking)
            }

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(SubtleFooterButtonStyle(color: palette.mutedText, hoverFill: palette.control, isHovered: ui.hoveredID == "quit"))
            .onHover { ui.setHover("quit", $0) }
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

    private func connectSavedTV(ip: String, name: String, macAddress: String? = nil, uuid: String? = nil) {
        ui.ipDraft = ip
        savedTVs.upsert(name: name, ip: ip, uuid: uuid)
        if let macAddress, !macAddress.isEmpty {
            savedTVs.updateMAC(macAddress, forIP: ip)
            ui.macDraft = macAddress
        }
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

    private func sendPasteText() {
        guard !ui.pasteText.isEmpty else { return }
        client.insertText(ui.pasteText)
        ui.pasteText = ""
    }

    private func sendURLToTV() {
        let draft = ui.pasteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty {
            if client.openURL(draft) {
                ui.pasteText = ""
                ui.showURLFeedback("Opened URL on TV", isError: false)
            } else {
                ui.showURLFeedback("Not a valid URL — use Send for plain text", isError: true)
            }
            return
        }
        guard let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !clip.isEmpty else {
            ui.showURLFeedback("Clipboard is empty", isError: true)
            return
        }
        if client.openURL(clip) {
            ui.showURLFeedback("Opened clipboard URL on TV", isError: false)
        } else {
            ui.showURLFeedback("Clipboard does not contain a valid URL", isError: true)
        }
    }
}

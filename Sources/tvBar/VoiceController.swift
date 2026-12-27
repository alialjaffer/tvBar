import AVFoundation
import Foundation
import Observation
import Speech

private final class SendableAudioRequestBox: @unchecked Sendable {
    let request: SFSpeechAudioBufferRecognitionRequest

    init(_ request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }
}

@MainActor
@Observable
final class VoiceController {
    private(set) var isListening = false
    private(set) var transcript = ""
    private(set) var statusMessage: String?

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var silenceTask: Task<Void, Never>?
    private var sessionID = 0
    private var isRequestingPermissions = false
    private var activeClient: WebOSClient?

    func toggleListening(client: WebOSClient) {
        if isListening {
            stop(commitTo: client)
        } else {
            guard !isRequestingPermissions else { return }
            start(client: client)
        }
    }

    func stop(commitTo client: WebOSClient? = nil) {
        let targetClient = client ?? activeClient
        let pendingText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)

        teardownAudioAndTask()

        if let targetClient, !pendingText.isEmpty {
            routeTranscript(pendingText, to: targetClient)
        }
    }

    private func start(client: WebOSClient) {
        activeClient = client
        statusMessage = nil
        transcript = ""

        sessionID += 1
        let currentSession = sessionID
        isRequestingPermissions = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            let authorized = await self.requestPermissions()
            self.isRequestingPermissions = false

            guard currentSession == self.sessionID else { return }
            guard authorized else { return }

            self.beginRecognition(session: currentSession, client: client)
        }
    }

    private func requestPermissions() async -> Bool {
        let speechStatus = await Self.requestSpeechAuthorization()
        switch speechStatus {
        case .authorized:
            break
        case .denied:
            statusMessage = "Speech recognition access denied in System Settings."
            return false
        case .restricted:
            statusMessage = "Speech recognition is restricted on this Mac."
            return false
        case .notDetermined:
            statusMessage = "Speech recognition permission was not granted."
            return false
        @unknown default:
            statusMessage = "Speech recognition is unavailable."
            return false
        }

        let micGranted = await Self.requestMicrophoneAuthorization()
        if !micGranted {
            statusMessage = "Microphone access denied in System Settings."
            return false
        }

        return true
    }

    private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private static func requestMicrophoneAuthorization() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    private func beginRecognition(session: Int, client: WebOSClient) {
        guard let recognizer = SFSpeechRecognizer() else {
            statusMessage = "Speech recognizer unavailable for current locale."
            return
        }
        guard recognizer.isAvailable else {
            statusMessage = "Speech recognizer is currently unavailable."
            return
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
            statusMessage = "No microphone input available."
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        let requestBox = SendableAudioRequestBox(request)
        inputNode.removeTap(onBus: 0)
        Self.installInputTap(on: inputNode, format: recordingFormat, requestBox: requestBox)

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            statusMessage = "Could not start microphone: \(error.localizedDescription)"
            return
        }

        audioEngine = engine
        recognitionRequest = request
        isListening = true
        statusMessage = recognizer.supportsOnDeviceRecognition ? "Listening on-device..." : "Listening..."

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let hasError = (error != nil)
            let errorDescription = error?.localizedDescription

            Task { @MainActor [weak self] in
                guard let self, session == self.sessionID else { return }

                if let text, !text.isEmpty {
                    let changed = (text != self.transcript)
                    self.transcript = text
                    if changed || self.silenceTask == nil {
                        self.scheduleSilenceFinalize(session: session, client: client)
                    }
                }

                if isFinal {
                    self.finalize(session: session, client: client)
                } else if hasError {
                    let pending = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.teardownAudioAndTask()
                    if !pending.isEmpty {
                        self.routeTranscript(pending, to: client)
                    } else if let errorDescription {
                        self.statusMessage = errorDescription
                    }
                }
            }
        }
    }

    private nonisolated static func installInputTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        requestBox: SendableAudioRequestBox
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            requestBox.request.append(buffer)
        }
    }

    private func scheduleSilenceFinalize(session: Int, client: WebOSClient) {
        silenceTask?.cancel()
        silenceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled, let self, session == self.sessionID else { return }
            self.finalize(session: session, client: client)
        }
    }

    private func finalize(session: Int, client: WebOSClient) {
        guard session == sessionID else { return }
        stop(commitTo: client)
    }

    private func teardownAudioAndTask() {
        sessionID += 1

        silenceTask?.cancel()
        silenceTask = nil

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        recognitionTask?.cancel()
        recognitionTask = nil

        isListening = false
        activeClient = nil
    }

    private func routeTranscript(_ rawText: String, to client: WebOSClient) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let normalized = trimmed
            .lowercased()
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))

        switch normalized {
        case "play":
            client.button("PLAY")
            statusMessage = "Play"
        case "pause":
            client.button("PAUSE")
            statusMessage = "Pause"
        case "mute":
            if !client.isMuted {
                client.button("MUTE")
            }
            statusMessage = "Muted"
        case "unmute":
            if client.isMuted {
                client.button("MUTE")
            }
            statusMessage = "Unmuted"
        case "volume up", "louder":
            client.button("VOLUMEUP")
            statusMessage = "Volume Up"
        case "volume down", "quieter":
            client.button("VOLUMEDOWN")
            statusMessage = "Volume Down"
        case "go home", "home":
            client.button("HOME")
            statusMessage = "Home"
        case "go back", "back":
            client.button("BACK")
            statusMessage = "Back"
        case "turn off tv", "power off":
            client.powerOff()
            statusMessage = "Powering off TV"
        default:
            if let target = extractLaunchTarget(from: normalized) {
                if let app = matchApp(named: target, in: client.apps) {
                    client.launchApp(app.id)
                    statusMessage = "Opened \(app.title)"
                    return
                }
                if let input = matchInput(named: target, in: client.inputs) {
                    client.switchInput(input.id)
                    statusMessage = "Switched to \(input.label)"
                    return
                }
            }
            client.insertText(trimmed)
            statusMessage = "Sent text"
        }
    }

    private func extractLaunchTarget(from normalized: String) -> String? {
        for prefix in ["open ", "launch "] {
            if normalized.hasPrefix(prefix) {
                let target = String(normalized.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return target.isEmpty ? nil : target
            }
        }
        return nil
    }

    private func matchApp(named target: String, in apps: [TVApp]) -> TVApp? {
        let compactTarget = target.filter { !$0.isWhitespace }
        if let exact = apps.first(where: {
            let title = $0.title.lowercased()
            return title == target || title.filter({ !$0.isWhitespace }) == compactTarget
        }) {
            return exact
        }
        return apps.first(where: {
            let title = $0.title.lowercased()
            return title.contains(target) || title.filter({ !$0.isWhitespace }).contains(compactTarget)
        })
    }

    private func matchInput(named target: String, in inputs: [TVInput]) -> TVInput? {
        let compactTarget = target.filter { !$0.isWhitespace }
        if let exact = inputs.first(where: {
            let label = $0.label.lowercased()
            let id = $0.id.lowercased()
            return label == target || id == target || label.filter({ !$0.isWhitespace }) == compactTarget
        }) {
            return exact
        }
        return inputs.first(where: {
            let label = $0.label.lowercased()
            return label.contains(target) || label.filter({ !$0.isWhitespace }).contains(compactTarget)
        })
    }
}

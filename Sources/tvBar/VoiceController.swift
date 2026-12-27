import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
final class VoiceController {
    private(set) var isListening = false
    private(set) var transcript = ""
    private(set) var statusMessage: String?

    private var microphone: MicrophoneCapture?
    private var recognitionTask: Task<Void, Never>?
    private var silenceTask: Task<Void, Never>?
    private var sessionID = 0
    private var isPreparing = false
    private var activeClient: WebOSClient?

    func toggleListening(client: WebOSClient) {
        if isListening {
            stop(commitTo: client)
        } else {
            guard !isPreparing else { return }
            start(client: client)
        }
    }

    func stop(commitTo client: WebOSClient? = nil) {
        let targetClient = client ?? activeClient
        let pendingText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)

        teardownAudioAndTask()
        transcript = ""

        if pendingText.isEmpty {
            statusMessage = "Didn't hear anything."
        } else if let targetClient {
            routeTranscript(pendingText, to: targetClient)
        }
    }

    private func start(client: WebOSClient) {
        activeClient = client
        statusMessage = nil
        transcript = ""

        sessionID += 1
        let currentSession = sessionID
        isPreparing = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isPreparing = false }
            guard await Self.requestMicrophoneAuthorization() else {
                self.statusMessage = "Allow tvBar in System Settings → Privacy & Security → Microphone."
                return
            }
            self.statusMessage = "Getting ready…"
            do {
                let recognition = try await SpeechRecognition.prepare(locale: .current) { [weak self] in
                    self?.statusMessage = "Downloading Apple's speech model…"
                }
                guard currentSession == self.sessionID else { return }
                try self.beginRecognition(recognition, session: currentSession, client: client)
            } catch {
                self.statusMessage = error.localizedDescription
            }
        }
    }

    private nonisolated static func requestMicrophoneAuthorization() async -> Bool {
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

    private func beginRecognition(_ recognition: SpeechRecognition, session: Int, client: WebOSClient) throws {
        let microphone = MicrophoneCapture()
        let audio = try microphone.start(format: recognition.format)
        self.microphone = microphone
        isListening = true
        statusMessage = "Listening on-device…"
        scheduleFinalize(after: .seconds(8), session: session, client: client)

        recognitionTask = Task { @MainActor [weak self] in
            do {
                try await recognition.run(audio) { [weak self] text in
                    guard let self, session == self.sessionID else { return }
                    self.hear(text, client: client)
                }
            } catch {
                guard let self, session == self.sessionID else { return }
                let heardNothing = self.transcript.isEmpty
                self.stop(commitTo: client)
                if heardNothing {
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    func hear(_ text: String, client: WebOSClient) {
        guard !text.isEmpty, text != transcript else { return }
        transcript = text
        scheduleFinalize(after: .milliseconds(1600), session: sessionID, client: client)
    }

    private func scheduleFinalize(after delay: Duration, session: Int, client: WebOSClient) {
        silenceTask?.cancel()
        silenceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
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

        microphone?.stop()
        microphone = nil

        recognitionTask?.cancel()
        recognitionTask = nil

        isListening = false
        activeClient = nil
    }

    private func routeTranscript(_ rawText: String, to client: WebOSClient) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let command = SpokenVolume.parse(trimmed) {
            run(command, on: client)
            return
        }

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

    private func run(_ command: SpokenVolume, on client: WebOSClient) {
        switch command {
        case .set(let level):
            client.endVolumeDrag(finalLevel: level)
            statusMessage = "Volume \(level)"
        case .adjust(let step):
            client.adjustVolume(by: step)
            statusMessage = client.volume.map { "Volume \($0)" } ?? (step > 0 ? "Volume Up" : "Volume Down")
        case .mute(let muted):
            if client.isMuted != muted {
                client.button("MUTE")
            }
            statusMessage = muted ? "Muted" : "Unmuted"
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

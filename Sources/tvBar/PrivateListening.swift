import AVFoundation
import Foundation
import Network
import Observation

@MainActor
@Observable
final class PrivateListening {
    private(set) var isActive = false
    private(set) var isConnecting = false
    private(set) var statusMessage: String?

    private static let defaultPort: UInt16 = 9000
    private static let maxConnectAttempts = 3
    private static let initialConnectDelay: Duration = .milliseconds(300)
    private static let retryConnectDelay: Duration = .milliseconds(350)
    private static let startRequestTimeout: Duration = .seconds(6)

    private var sessionGeneration = 0
    private var streamRequested = false
    private weak var activeClient: WebOSClient?
    private var connectTask: Task<Void, Never>?
    private var pipeline: PCMStreamPipeline?

    init() {}

    func toggle(client: WebOSClient) {
        if isActive || isConnecting {
            stop(client: client)
        } else {
            start(client: client)
        }
    }

    func start(client: WebOSClient) {
        guard !isActive, !isConnecting else { return }

        guard client.status == .connected else {
            statusMessage = "Connect to your TV first."
            return
        }

        let host = client.ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            statusMessage = "TV IP address is missing."
            return
        }

        sessionGeneration += 1
        let generation = sessionGeneration

        activeClient = client
        streamRequested = true
        isConnecting = true
        isActive = false
        statusMessage = "Starting Private Listening..."

        connectTask?.cancel()
        connectTask = Task { [weak self] in
            try? await Task.sleep(for: Self.startRequestTimeout)
            guard !Task.isCancelled, let self, generation == self.sessionGeneration, self.isConnecting else { return }
            self.finishWithError(
                "TV did not respond — Private Listening may not be supported on this model.",
                notifyTV: false
            )
        }

        client.request(
            uri: "ssap://com.webos.service.soundshare/startStreamOut",
            payload: ["type": "pcm", "port": Int(Self.defaultPort)]
        ) { [weak self] msg in
            guard let self, generation == self.sessionGeneration else { return }
            self.connectTask?.cancel()
            self.connectTask = nil

            let payload = msg["payload"] as? [String: Any] ?? [:]
            if Self.isSSAPError(msg, payload: payload) {
                let rawError = (payload["errorText"] as? String)
                    ?? (msg["error"] as? String)
                    ?? ""
                self.finishWithError(Self.friendlyErrorMessage(from: rawError), notifyTV: false)
                return
            }

            let port = Self.parsePort(from: payload) ?? Self.defaultPort
            self.statusMessage = "Connecting to TV audio..."
            self.connectTask = Task { [weak self] in
                try? await Task.sleep(for: Self.initialConnectDelay)
                guard !Task.isCancelled, let self, generation == self.sessionGeneration else { return }
                self.startPipelineAttempt(host: host, port: port, generation: generation, attempt: 1)
            }
        }
    }

    func stop(client: WebOSClient? = nil) {
        let targetClient = client ?? activeClient
        let shouldNotifyTV = streamRequested || isActive || isConnecting

        sessionGeneration += 1
        connectTask?.cancel()
        connectTask = nil

        pipeline?.stop()
        pipeline = nil

        activeClient = nil
        streamRequested = false
        isActive = false
        isConnecting = false
        statusMessage = nil

        if shouldNotifyTV, let targetClient, targetClient.status == .connected {
            targetClient.request(
                uri: "ssap://com.webos.service.soundshare/stopStreamOut",
                payload: [:]
            )
        }
    }

    // MARK: - Connection & Pipeline Management

    private func startPipelineAttempt(host: String, port: UInt16, generation: Int, attempt: Int) {
        guard generation == sessionGeneration else { return }

        pipeline?.stop()
        pipeline = nil

        let newPipeline = PCMStreamPipeline(
            host: host,
            port: port,
            onReady: { [weak self] in
                Task { @MainActor in
                    guard let self, generation == self.sessionGeneration else { return }
                    self.isConnecting = false
                    self.isActive = true
                    self.statusMessage = "Streaming TV audio to Mac"
                }
            },
            onFailure: { [weak self] message, hadConnected in
                Task { @MainActor in
                    guard let self, generation == self.sessionGeneration else { return }
                    if !hadConnected, attempt < Self.maxConnectAttempts {
                        self.pipeline?.stop()
                        self.pipeline = nil
                        self.connectTask?.cancel()
                        self.connectTask = Task { [weak self] in
                            try? await Task.sleep(for: Self.retryConnectDelay)
                            guard !Task.isCancelled, let self, generation == self.sessionGeneration else { return }
                            self.startPipelineAttempt(
                                host: host,
                                port: port,
                                generation: generation,
                                attempt: attempt + 1
                            )
                        }
                    } else {
                        self.finishWithError(message, notifyTV: true)
                    }
                }
            },
            onEnded: { [weak self] in
                Task { @MainActor in
                    guard let self, generation == self.sessionGeneration else { return }
                    self.pipeline?.stop()
                    self.pipeline = nil
                    self.connectTask?.cancel()
                    self.connectTask = nil
                    self.activeClient = nil
                    self.streamRequested = false
                    self.isConnecting = false
                    self.isActive = false
                    self.statusMessage = "TV audio stream ended."
                }
            }
        )

        pipeline = newPipeline
        newPipeline.start()
    }

    private func finishWithError(_ message: String, notifyTV: Bool) {
        let targetClient = activeClient
        let shouldNotify = notifyTV && streamRequested

        sessionGeneration += 1
        connectTask?.cancel()
        connectTask = nil

        pipeline?.stop()
        pipeline = nil

        activeClient = nil
        streamRequested = false
        isActive = false
        isConnecting = false
        statusMessage = message

        if shouldNotify, let targetClient, targetClient.status == .connected {
            targetClient.request(
                uri: "ssap://com.webos.service.soundshare/stopStreamOut",
                payload: [:]
            )
        }
    }

    // MARK: - Helpers

    private static func isSSAPError(_ msg: [String: Any], payload: [String: Any]) -> Bool {
        if msg["type"] as? String == "error" {
            return true
        }
        if let returnValue = payload["returnValue"] as? Bool, !returnValue {
            return true
        }
        return false
    }

    private static func parsePort(from payload: [String: Any]) -> UInt16? {
        if let portInt = payload["port"] as? Int, portInt > 0, portInt <= Int(UInt16.max) {
            return UInt16(portInt)
        }
        if let portStr = payload["port"] as? String,
           let portInt = Int(portStr.trimmingCharacters(in: .whitespacesAndNewlines)),
           portInt > 0, portInt <= Int(UInt16.max) {
            return UInt16(portInt)
        }
        return nil
    }

    private static func friendlyErrorMessage(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if trimmed.isEmpty
            || lower.contains("404")
            || lower.contains("no such service")
            || lower.contains("not found")
            || lower.contains("not supported")
            || lower.contains("unsupported")
            || lower.contains("permission")
            || lower.contains("denied")
            || lower.contains("401")
            || lower.contains("403") {
            return "Private Listening is not supported on this TV."
        }
        return "Private Listening failed: \(trimmed)"
    }
}

// MARK: - Off-MainActor TCP → PCM Audio Pipeline

private final class PCMStreamPipeline: @unchecked Sendable {
    private static let sampleRate: Double = 48_000
    private static let channelCount: AVAudioChannelCount = 2
    private static let bytesPerStereoInt16Frame = 4
    private static let maxReceiveChunkSize = 16_384
    private static let maxInFlightBuffers = 48
    private static let int16ToFloatScale: Float = 1.0 / 32_768.0

    private let host: String
    private let port: UInt16
    private let onReady: @Sendable () -> Void
    private let onFailure: @Sendable (String, Bool) -> Void
    private let onEnded: @Sendable () -> Void

    private let queue = DispatchQueue(label: "com.tvbar.private-listening", qos: .userInteractive)

    // All mutable state below is accessed exclusively on `queue`.
    private var connection: NWConnection?
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var audioFormat: AVAudioFormat?
    private var configObserver: (any NSObjectProtocol)?
    private var pendingBytes = Data()
    private var inFlightBuffers = 0
    private var hasBecomeReady = false
    private var isStopped = false

    init(
        host: String,
        port: UInt16,
        onReady: @escaping @Sendable () -> Void,
        onFailure: @escaping @Sendable (String, Bool) -> Void,
        onEnded: @escaping @Sendable () -> Void
    ) {
        self.host = host
        self.port = port
        self.onReady = onReady
        self.onFailure = onFailure
        self.onEnded = onEnded
    }

    deinit {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        connection?.cancel()
        playerNode?.stop()
        engine?.stop()
    }

    func start() {
        queue.async { [weak self] in
            self?.startLocked()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.tearDownLocked()
        }
    }

    private func startLocked() {
        guard !isStopped else { return }

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            tearDownLocked()
            onFailure("Invalid audio stream port (\(port)).", false)
            return
        }

        guard setupAudioEngineLocked() else {
            tearDownLocked()
            onFailure("Could not start Mac audio output.", false)
            return
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.connectionTimeout = 3
        let parameters = NWParameters(tls: nil, tcp: tcpOptions)

        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        self.connection = conn

        conn.stateUpdateHandler = { [weak self] state in
            guard let self, !self.isStopped else { return }
            switch state {
            case .ready:
                if !self.hasBecomeReady {
                    self.hasBecomeReady = true
                    self.onReady()
                    self.receiveNextChunkLocked()
                }
            case .waiting(let error):
                if !self.hasBecomeReady {
                    self.tearDownLocked()
                    self.onFailure(
                        "Could not connect to TV audio stream on port \(self.port) (\(error.localizedDescription)).",
                        false
                    )
                }
            case .failed(let error):
                let hadConnected = self.hasBecomeReady
                self.tearDownLocked()
                if hadConnected {
                    self.onFailure("TV audio connection lost (\(error.localizedDescription)).", true)
                } else {
                    self.onFailure(
                        "Could not connect to TV audio stream on port \(self.port).",
                        false
                    )
                }
            case .cancelled:
                break
            default:
                break
            }
        }

        conn.start(queue: queue)
    }

    private func setupAudioEngineLocked() -> Bool {
        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: Self.sampleRate,
            channels: Self.channelCount
        ) else {
            return false
        }

        let newEngine = AVAudioEngine()
        let newPlayer = AVAudioPlayerNode()

        newEngine.attach(newPlayer)
        newEngine.connect(newPlayer, to: newEngine.mainMixerNode, format: format)

        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: newEngine,
            queue: nil
        ) { [weak self] _ in
            self?.queue.async { [weak self] in
                self?.handleEngineConfigurationChangeLocked()
            }
        }

        do {
            try newEngine.start()
            newPlayer.play()
        } catch {
            NotificationCenter.default.removeObserver(observer)
            newEngine.stop()
            return false
        }

        self.audioFormat = format
        self.engine = newEngine
        self.playerNode = newPlayer
        self.configObserver = observer
        return true
    }

    private func handleEngineConfigurationChangeLocked() {
        guard !isStopped, let engine, let playerNode else { return }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                let hadConnected = hasBecomeReady
                tearDownLocked()
                onFailure("Mac audio output stopped unexpectedly.", hadConnected)
                return
            }
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    private func receiveNextChunkLocked() {
        guard !isStopped, let connection else { return }

        connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: Self.maxReceiveChunkSize
        ) { [weak self] data, _, isComplete, error in
            guard let self, !self.isStopped else { return }

            if let data, !data.isEmpty {
                self.processPCMChunkLocked(data)
            }

            if let error {
                let hadConnected = self.hasBecomeReady
                self.tearDownLocked()
                self.onFailure("TV audio stream error (\(error.localizedDescription)).", hadConnected)
                return
            }

            if isComplete {
                self.tearDownLocked()
                self.onEnded()
                return
            }

            self.receiveNextChunkLocked()
        }
    }

    private func processPCMChunkLocked(_ incoming: Data) {
        let combined: Data
        if pendingBytes.isEmpty {
            combined = incoming
        } else {
            var merged = Data(capacity: pendingBytes.count + incoming.count)
            merged.append(pendingBytes)
            merged.append(incoming)
            pendingBytes.removeAll(keepingCapacity: true)
            combined = merged
        }

        let totalBytes = combined.count
        let frameCount = totalBytes / Self.bytesPerStereoInt16Frame
        let remainder = totalBytes % Self.bytesPerStereoInt16Frame

        if remainder > 0 {
            pendingBytes = Data(combined.suffix(remainder))
        }

        guard frameCount > 0,
              let format = audioFormat,
              let engine,
              let playerNode else {
            return
        }

        // Prevent unbounded latency if the output device stalls briefly.
        guard inFlightBuffers < Self.maxInFlightBuffers else { return }

        if !engine.isRunning {
            try? engine.start()
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }

        let audioFrameCount = AVAudioFrameCount(frameCount)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: audioFrameCount),
              let channelData = buffer.floatChannelData else {
            return
        }

        buffer.frameLength = audioFrameCount
        let leftChannel = channelData[0]
        let rightChannel = channelData[1]
        let scale = Self.int16ToFloatScale

        combined.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            for frame in 0..<frameCount {
                let offset = frame * Self.bytesPerStereoInt16Frame
                let leftBits = UInt16(base[offset]) | (UInt16(base[offset + 1]) << 8)
                let rightBits = UInt16(base[offset + 2]) | (UInt16(base[offset + 3]) << 8)
                leftChannel[frame] = Float(Int16(bitPattern: leftBits)) * scale
                rightChannel[frame] = Float(Int16(bitPattern: rightBits)) * scale
            }
        }

        inFlightBuffers += 1
        playerNode.scheduleBuffer(buffer) { [weak self] in
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.inFlightBuffers = max(0, self.inFlightBuffers - 1)
            }
        }
    }

    private func tearDownLocked() {
        guard !isStopped else { return }
        isStopped = true

        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }

        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil

        playerNode?.stop()
        engine?.stop()
        playerNode = nil
        engine = nil
        audioFormat = nil

        pendingBytes.removeAll(keepingCapacity: false)
        inFlightBuffers = 0
    }
}

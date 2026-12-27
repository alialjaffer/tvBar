import AppKit
import CryptoKit
import Foundation
import Observation
import Security
import TVBarStorage

enum ConnectionStatus: String {
    case disconnected
    case connecting
    case pairing
    case connected
    case error

    var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .pairing: return "Accept on TV"
        case .connected: return "Connected"
        case .error: return "Reconnecting..."
        }
    }
}

private final class TrustAllSessionDelegate: NSObject, URLSessionDelegate, URLSessionWebSocketDelegate, @unchecked Sendable {
    var onOpen: (@Sendable () -> Void)?
    var onClose: (@Sendable (Error?) -> Void)?
    var onFingerprint: (@Sendable (String) -> Void)?

    static func leafCertSHA256(from trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return nil
        }
        let data = SecCertificateCopyData(leaf) as Data
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            if let fp = Self.leafCertSHA256(from: trust) {
                onFingerprint?(fp)
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        onOpen?()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        onClose?(nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error {
            onClose?(error)
        }
    }
}

@Observable
@MainActor
final class WebOSClient {
    var ip: String {
        didSet { UserDefaults.standard.set(ip, forKey: "tvbar.lastIP") }
    }
    var status: ConnectionStatus = .disconnected
    var pointerReady = false
    var keyboardFocused = false
    var isMuted = false
    var volume: Int?
    var soundOutput: String?
    var pictureMode: String?
    var backlight: Int?
    var soundMode: String?
    var isExternalAudio: Bool {
        guard volume == nil, let output = soundOutput?.lowercased() else { return false }
        return output.contains("arc")
            || output.contains("optical")
            || output.contains("bt")
            || output.contains("external")
    }
    var webOSMajorVersion: Int?
    var tvModelName: String?
    var isScreenOff = false
    var powerState: String?
    private(set) var isAsleep = false
    var runningAppIDs: Set<String> = []
    var energySaving: String?
    var isAwaitingPin = false
    var isTurningOff = false
    var apps: [TVApp] = []
    var inputs: [TVInput] = []
    struct IdentityMismatch: Equatable {
        let ip: String
        let expectedFingerprint: String
        let observedFingerprint: String
    }

    var foregroundAppId: String?
    var errorMessage: String?
    var identityMismatch: IdentityMismatch?
    var expectedFingerprintForIP: ((String) -> String?)?
    var onFingerprintObserved: ((String, String) -> Void)?
    var onConnected: ((String) -> Void)?
    var onAvailabilityChanged: ((String, Set<TVFeature>) -> Void)?
    var wakeOnWiFiDisabled = false
    let features: FeatureAvailability
    private(set) var notice: String?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var confirmedSettings = ConfirmedSettings()

    private struct ConfirmedSettings {
        var pictureMode: String?
        var backlight: Int?
        var soundMode: String?
        var energySaving: String?
    }
    var onForgetIdentity: ((String) -> Void)?

    private var ssapSession: URLSession?
    private var ssapDelegate: TrustAllSessionDelegate?
    private var ssapTask: URLSessionWebSocketTask?

    private var pointerSession: URLSession?
    private var pointerDelegate: TrustAllSessionDelegate?
    private var pointerTask: URLSessionWebSocketTask?

    private var reqCounter = 0
    private var callbacks: [String: (persistent: Bool, handler: ([String: Any]) -> Void)] = [:]
    private var connectGeneration = 0
    private var openContinuation: CheckedContinuation<Bool, Never>?
    private var keepaliveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var turningOffTask: Task<Void, Never>?
    private var volumeThrottleTask: Task<Void, Never>?
    private var pendingVolume: Int?
    private var lastVolumeSentAt: ContinuousClock.Instant?
    private var isDraggingVolume = false
    private var reconnectAttempt = 0
    private var pointerReconnecting = false
    private var intentionalDisconnect = false
    private var pendingPairingType = "PROMPT"
    private var lastObservedFingerprint: String?
    private var activeConnectIP = ""

    init(features: FeatureAvailability = FeatureAvailability()) {
        self.features = features
        self.ip = UserDefaults.standard.string(forKey: "tvbar.lastIP") ?? ""
    }

    func connect(to newIP: String? = nil) {
        startConnection(to: newIP, pairingType: "PROMPT")
    }

    func connectWithPIN(to newIP: String? = nil) {
        startConnection(to: newIP, pairingType: "PIN")
    }

    private func startConnection(to newIP: String?, pairingType: String) {
        if let newIP {
            ip = newIP.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !ip.isEmpty else { return }

        pendingPairingType = pairingType
        activeConnectIP = ip
        lastObservedFingerprint = nil
        identityMismatch = nil
        isAwaitingPin = false
        clearTurningOff()
        intentionalDisconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        tearDownSockets()

        connectGeneration += 1
        let gen = connectGeneration
        status = .connecting
        errorMessage = nil
        DiagnosticsLog.log("ssap", "Connecting to \(ip) (pairing=\(pairingType))")

        let urls = [
            URL(string: "wss://\(ip):3001")!,
            URL(string: "ws://\(ip):3000")!,
        ]

        Task {
            await tryConnect(urls: urls, index: 0, generation: gen)
        }
    }

    func trustMismatchAndRepair() {
        guard let mismatch = identityMismatch else { return }
        identityMismatch = nil
        deleteClientKey(for: mismatch.ip)
        onForgetIdentity?(mismatch.ip)
        connect(to: mismatch.ip)
    }

    func cancelMismatch() {
        identityMismatch = nil
        disconnect()
    }

    func forgetCredentials(for ip: String) {
        deleteClientKey(for: ip)
    }

    func submitPIN(_ pin: String) {
        let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        request(uri: "ssap://pairing/setPin", payload: ["pin": trimmed]) { [weak self] msg in
            guard let self else { return }
            if Self.isSSAPError(msg) {
                self.errorMessage = msg["error"] as? String ?? "Invalid PIN"
            }
        }
    }

    func disconnect() {
        intentionalDisconnect = true
        isAwaitingPin = false
        clearTurningOff()
        reconnectTask?.cancel()
        reconnectTask = nil
        tearDownSockets()
        status = .disconnected
        errorMessage = nil
    }

    private func clearTurningOff() {
        turningOffTask?.cancel()
        turningOffTask = nil
        isTurningOff = false
    }

    private func tearDownSockets() {
        connectGeneration += 1
        keepaliveTask?.cancel()
        keepaliveTask = nil
        if let cont = openContinuation {
            openContinuation = nil
            cont.resume(returning: false)
        }
        tearDownPointerSocket()

        ssapTask?.cancel(with: .normalClosure, reason: nil)
        ssapTask = nil
        ssapSession?.invalidateAndCancel()
        ssapSession = nil
        ssapDelegate = nil

        callbacks.removeAll()
        volumeThrottleTask?.cancel()
        volumeThrottleTask = nil
        pendingVolume = nil
        isDraggingVolume = false
        keyboardFocused = false
        foregroundAppId = nil
        runningAppIDs.removeAll()
        powerState = nil
        isAsleep = false
        isScreenOff = false
    }

    private func tearDownPointerSocket() {
        pointerTask?.cancel(with: .normalClosure, reason: nil)
        pointerTask = nil
        pointerSession?.invalidateAndCancel()
        pointerSession = nil
        pointerDelegate = nil
        pointerReady = false
        pointerReconnecting = false
    }

    func ensureConnected() {
        if status == .disconnected || status == .error {
            connect()
        } else if status == .connected && !pointerReady {
            reconnectPointerIfNeeded(generation: connectGeneration)
        }
    }

    private func makeWebSocketSession(delegate: TrustAllSessionDelegate) -> URLSession {
        let config = URLSessionConfiguration.default
        // Never use a short timeoutIntervalForRequest on long-lived WebSockets,
        // or URLSession will time out idle receive() calls and kill the socket.
        config.timeoutIntervalForRequest = 86400
        config.timeoutIntervalForResource = 86400
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    private func tryConnect(urls: [URL], index: Int, generation: Int) async {
        guard generation == connectGeneration, index < urls.count else { return }
        let url = urls[index]

        let opened: Bool = await withCheckedContinuation { continuation in
            self.openContinuation = continuation
            let delegate = TrustAllSessionDelegate()
            let session = makeWebSocketSession(delegate: delegate)
            let task = session.webSocketTask(with: url)

            // Handshake-only timeout (4s) without poisoning idle receive()
            let handshakeTimer = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self, generation == self.connectGeneration else { return }
                if let cont = self.openContinuation {
                    self.openContinuation = nil
                    cont.resume(returning: false)
                }
            }

            delegate.onFingerprint = { fp in
                Task { @MainActor in
                    guard generation == self.connectGeneration else { return }
                    self.lastObservedFingerprint = fp
                }
            }

            delegate.onOpen = {
                Task { @MainActor in
                    handshakeTimer.cancel()
                    if let cont = self.openContinuation {
                        self.openContinuation = nil
                        cont.resume(returning: true)
                    }
                }
            }

            delegate.onClose = { err in
                Task { @MainActor in
                    handshakeTimer.cancel()
                    if let cont = self.openContinuation {
                        self.openContinuation = nil
                        cont.resume(returning: false)
                    } else if generation == self.connectGeneration {
                        self.handleSSAPDrop(error: err)
                    }
                }
            }

            self.ssapDelegate = delegate
            self.ssapSession = session
            self.ssapTask = task
            task.resume()
        }

        guard generation == connectGeneration else { return }

        if opened {
            reconnectAttempt = 0
            let expected = expectedFingerprintForIP?(activeConnectIP)
            let observed = lastObservedFingerprint
            if let expected, !expected.isEmpty {
                if let observed, observed != expected {
                    DiagnosticsLog.log("security", "TLS fingerprint mismatch at \(activeConnectIP)")
                    intentionalDisconnect = true
                    tearDownSockets()
                    identityMismatch = IdentityMismatch(
                        ip: activeConnectIP,
                        expectedFingerprint: expected,
                        observedFingerprint: observed
                    )
                    status = .error
                    errorMessage = "TV identity changed at \(activeConnectIP)"
                    return
                }
                if observed == nil && url.scheme?.lowercased() == "ws" {
                    DiagnosticsLog.log("security", "Refusing plaintext downgrade for pinned TV \(activeConnectIP)")
                    intentionalDisconnect = true
                    tearDownSockets()
                    identityMismatch = IdentityMismatch(
                        ip: activeConnectIP,
                        expectedFingerprint: expected,
                        observedFingerprint: "plaintext (ws://)"
                    )
                    status = .error
                    errorMessage = "TV refused TLS at \(activeConnectIP)"
                    return
                }
            }
            DiagnosticsLog.log("ssap", "Connected to \(DiagnosticsLog.redactURL(url))")
            listenSSAP(generation: generation)
            sendRegister()
        } else {
            ssapTask?.cancel()
            ssapSession?.invalidateAndCancel()
            ssapTask = nil
            ssapSession = nil
            ssapDelegate = nil

            if index + 1 < urls.count {
                await tryConnect(urls: urls, index: index + 1, generation: generation)
            } else {
                status = .error
                errorMessage = "Could not reach \(ip)"
                DiagnosticsLog.log("ssap", "Failed to reach \(ip)")
                scheduleReconnect()
            }
        }
    }

    private func handleSSAPDrop(error: Error?) {
        tearDownPointerSocket()
        keepaliveTask?.cancel()
        keepaliveTask = nil
        keyboardFocused = false
        foregroundAppId = nil
        runningAppIDs.removeAll()
        powerState = nil
        isAsleep = false
        isScreenOff = false
        isAwaitingPin = false
        if !intentionalDisconnect {
            DiagnosticsLog.log("ssap", "Socket dropped: \(error?.localizedDescription ?? "closed")")
            status = .connecting
            errorMessage = nil
            scheduleReconnect()
        } else {
            DiagnosticsLog.log("ssap", "Disconnected intentionally")
            status = .disconnected
        }
    }

    private func scheduleReconnect() {
        guard !intentionalDisconnect else { return }
        reconnectTask?.cancel()
        reconnectAttempt = min(reconnectAttempt + 1, 4)
        let delay = Double(reconnectAttempt) * 1.5
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, !self.intentionalDisconnect else { return }
            self.connect()
        }
    }

    private func startKeepalive(generation: Int) {
        keepaliveTask?.cancel()
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled, let self, generation == self.connectGeneration else { return }

                // Ping main SSAP socket
                if let ssap = self.ssapTask {
                    ssap.sendPing { [weak self] err in
                        if err != nil {
                            Task { @MainActor in
                                guard let self, generation == self.connectGeneration else { return }
                                self.handleSSAPDrop(error: err)
                            }
                        }
                    }
                }

                // Ping pointer socket (or re-acquire if dropped)
                if let ptr = self.pointerTask, self.pointerReady {
                    ptr.sendPing { [weak self] err in
                        if err != nil {
                            Task { @MainActor in
                                guard let self, generation == self.connectGeneration else { return }
                                self.reconnectPointerIfNeeded(generation: generation)
                            }
                        }
                    }
                } else if self.status == .connected {
                    self.reconnectPointerIfNeeded(generation: generation)
                }
            }
        }
    }

    private func listenSSAP(generation: Int) {
        guard generation == connectGeneration, let task = ssapTask else { return }
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, generation == self.connectGeneration else { return }
                switch result {
                case .success(let message):
                    let text: String?
                    switch message {
                    case .string(let s): text = s
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: text = nil
                    }
                    if let text {
                        self.handleSSAPMessage(text)
                    }
                    self.listenSSAP(generation: generation)
                case .failure(let err):
                    self.handleSSAPDrop(error: err)
                }
            }
        }
    }

    private func listenPointer(task: URLSessionWebSocketTask, generation: Int) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, generation == self.connectGeneration, self.pointerTask === task else { return }
                switch result {
                case .success:
                    self.listenPointer(task: task, generation: generation)
                case .failure:
                    self.reconnectPointerIfNeeded(generation: generation)
                }
            }
        }
    }

    private func handleSSAPMessage(_ raw: String) {
        guard let data = raw.data(using: .utf8),
              let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }

        let type = msg["type"] as? String ?? ""
        let id = msg["id"] as? String ?? ""
        let payload = msg["payload"] as? [String: Any] ?? [:]

        if type == "response", id == "register_0" {
            let pairingType = payload["pairingType"] as? String
            if pairingType == "PROMPT" {
                status = .pairing
                isAwaitingPin = false
                errorMessage = nil
            } else if pairingType == "PIN" {
                status = .pairing
                isAwaitingPin = true
                errorMessage = nil
            }
            return
        }

        if type == "registered" {
            if let key = payload["client-key"] as? String, !key.isEmpty {
                saveClientKey(key, for: ip)
            }
            if let fp = lastObservedFingerprint {
                onFingerprintObserved?(ip, fp)
            }
            status = .connected
            isAwaitingPin = false
            pendingPairingType = "PROMPT"
            clearTurningOff()
            errorMessage = nil
            DiagnosticsLog.log("ssap", "Registered with \(ip)")
            let gen = connectGeneration
            setupPointerSocket(generation: gen)
            fetchSoftwareInfo()
            subscribeKeyboard()
            subscribeAudio()
            subscribeSoundOutput()
            subscribePictureAndSoundSettings()
            fetchLaunchPoints()
            fetchInputs()
            subscribeForegroundApp()
            subscribeRunningApps()
            subscribePowerState()
            startKeepalive(generation: gen)
            onConnected?(ip)
            checkFeatures()
            return
        }

        if type == "error", id == "register_0" {
            status = .error
            isAwaitingPin = false
            errorMessage = msg["error"] as? String ?? "Pairing rejected"
            DiagnosticsLog.log("ssap", "Registration error: \(errorMessage ?? "unknown")")
            return
        }

        if !id.isEmpty, let entry = callbacks[id] {
            if !entry.persistent {
                callbacks.removeValue(forKey: id)
            }
            entry.handler(msg)
        }
    }

    private func sendJSON(_ obj: [String: Any]) {
        guard let task = ssapTask,
              let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return }
        let gen = connectGeneration
        task.send(.string(text)) { [weak self] err in
            if let err {
                Task { @MainActor in
                    guard let self, gen == self.connectGeneration else { return }
                    self.handleSSAPDrop(error: err)
                }
            }
        }
    }

    private func sendRegister() {
        var payload = Self.registrationPayload
        payload["pairingType"] = pendingPairingType
        if pendingPairingType == "PIN" {
            payload["forcePairing"] = true
        } else if let saved = loadClientKey(for: ip) {
            payload["client-key"] = saved
        }
        sendJSON([
            "type": "register",
            "id": "register_0",
            "payload": payload,
        ])
    }

    func request(uri: String, payload: [String: Any] = [:], completion: (([String: Any]) -> Void)? = nil) {
        reqCounter += 1
        let id = "req_\(reqCounter)"
        if let completion {
            callbacks[id] = (false, completion)
        }
        sendJSON([
            "id": id,
            "type": "request",
            "uri": uri,
            "payload": payload,
        ])
    }

    func subscribe(uri: String, payload: [String: Any] = [:], onEvent: @escaping ([String: Any]) -> Void) {
        reqCounter += 1
        let id = "sub_\(reqCounter)"
        callbacks[id] = (true, onEvent)
        var message: [String: Any] = [
            "id": id,
            "type": "subscribe",
            "uri": uri,
        ]
        if !payload.isEmpty {
            message["payload"] = payload
        }
        sendJSON(message)
    }

    private func reconnectPointerIfNeeded(generation: Int) {
        guard generation == connectGeneration, status == .connected, !pointerReconnecting else { return }
        tearDownPointerSocket()
        pointerReconnecting = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, generation == self.connectGeneration, self.status == .connected else { return }
            self.setupPointerSocket(generation: generation)
        }
    }

    private func setupPointerSocket(generation: Int) {
        request(uri: "ssap://com.webos.service.networkinput/getPointerInputSocket") { [weak self] msg in
            guard let self, generation == self.connectGeneration else { return }
            guard let payload = msg["payload"] as? [String: Any],
                  let path = payload["socketPath"] as? String,
                  let url = URL(string: path) else {
                self.pointerReconnecting = false
                return
            }

            self.tearDownPointerSocket()
            let delegate = TrustAllSessionDelegate()
            let session = self.makeWebSocketSession(delegate: delegate)
            let task = session.webSocketTask(with: url)

            delegate.onOpen = {
                Task { @MainActor in
                    guard generation == self.connectGeneration, self.pointerTask === task else { return }
                    self.pointerReady = true
                    self.pointerReconnecting = false
                    self.listenPointer(task: task, generation: generation)
                }
            }
            delegate.onClose = { _ in
                Task { @MainActor in
                    guard generation == self.connectGeneration, self.pointerTask === task else { return }
                    self.reconnectPointerIfNeeded(generation: generation)
                }
            }

            self.pointerDelegate = delegate
            self.pointerSession = session
            self.pointerTask = task
            task.resume()
        }
    }

    private func subscribeKeyboard() {
        subscribe(uri: "ssap://com.webos.service.ime/registerRemoteKeyboard") { [weak self] msg in
            guard let self, let payload = msg["payload"] as? [String: Any] else { return }
            if let widget = payload["currentWidget"] as? [String: Any],
               let focus = widget["focus"] as? Bool {
                self.keyboardFocused = focus
            } else if let fc = payload["focusChanged"] as? [String: Any],
                      let focus = fc["focused"] as? Bool {
                self.keyboardFocused = focus
            }
        }
    }

    private func subscribeAudio() {
        subscribe(uri: "ssap://audio/getVolume") { [weak self] msg in
            guard let self, let payload = msg["payload"] as? [String: Any] else { return }
            if let volStatus = payload["volumeStatus"] as? [String: Any] {
                if let muted = volStatus["muteStatus"] as? Bool {
                    self.isMuted = muted
                }
                if !self.isDraggingVolume, let volume = volStatus["volume"] as? Int {
                    self.volume = volume
                }
            } else {
                if let muted = payload["muted"] as? Bool {
                    self.isMuted = muted
                }
                if !self.isDraggingVolume, let volume = payload["volume"] as? Int {
                    self.volume = volume
                }
            }
        }
    }

    private func fetchSoftwareInfo() {
        request(uri: "ssap://com.webos.service.update/getCurrentSWInformation") { [weak self] msg in
            guard let self, let payload = msg["payload"] as? [String: Any] else { return }
            if let model = (payload["model_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !model.isEmpty {
                self.tvModelName = model
            }
            if let productName = payload["product_name"] as? String,
               let parsed = Self.parseWebOSMajorVersion(from: productName) {
                self.webOSMajorVersion = parsed
            } else if let majorInt = payload["major_ver"] as? Int {
                self.webOSMajorVersion = majorInt
            } else if let majorStr = payload["major_ver"] as? String,
                      let parsed = Int(majorStr.trimmingCharacters(in: .whitespacesAndNewlines)) {
                self.webOSMajorVersion = parsed
            }
        }
    }

    private func subscribeSoundOutput() {
        subscribe(uri: "ssap://audio/getSoundOutput") { [weak self] msg in
            guard let self, let payload = msg["payload"] as? [String: Any] else { return }
            if let output = payload["soundOutput"] as? String, !output.isEmpty {
                self.soundOutput = output
            }
        }
    }

    private func subscribePictureAndSoundSettings() {
        // One refused key makes the TV reject the whole request, so each key gets its own.
        for key in ["pictureMode", "backlight", "energySaving"] {
            subscribe(
                uri: "ssap://settings/getSystemSettings",
                payload: ["category": "picture", "keys": [key]]
            ) { [weak self] msg in
                self?.applyPictureSettings(from: msg)
            }
        }

        subscribe(
            uri: "ssap://settings/getSystemSettings",
            payload: ["category": "sound", "keys": ["soundMode"]]
        ) { [weak self] msg in
            guard let self,
                  let payload = msg["payload"] as? [String: Any],
                  let settings = payload["settings"] as? [String: Any] else { return }
            if let mode = settings["soundMode"] as? String, !mode.isEmpty {
                self.soundMode = mode
                self.confirmedSettings.soundMode = mode
            }
        }
    }

    func applyPictureSettings(from msg: [String: Any]) {
        guard let payload = msg["payload"] as? [String: Any],
              let settings = payload["settings"] as? [String: Any] else { return }
        if let mode = settings["pictureMode"] as? String, !mode.isEmpty {
            pictureMode = mode
            confirmedSettings.pictureMode = mode
        }
        if let saving = settings["energySaving"] as? String, !saving.isEmpty {
            energySaving = saving
            confirmedSettings.energySaving = saving
        }
        if let level = settings["backlight"] as? Int {
            backlight = level
            confirmedSettings.backlight = level
        } else if let levelStr = settings["backlight"] as? String,
                  let level = Int(levelStr.trimmingCharacters(in: .whitespacesAndNewlines)) {
            backlight = level
            confirmedSettings.backlight = level
        }
    }

    static func isSSAPError(_ msg: [String: Any]) -> Bool {
        if msg["type"] as? String == "error" { return true }
        if let payload = msg["payload"] as? [String: Any],
           let rv = payload["returnValue"] as? Bool, !rv {
            return true
        }
        return false
    }

    static func parseWebOSMajorVersion(from productName: String) -> Int? {
        let lower = productName.lowercased()
        let searchRange: Range<String.Index>
        if let webosRange = lower.range(of: "webos") {
            searchRange = webosRange.upperBound..<lower.endIndex
        } else {
            searchRange = lower.startIndex..<lower.endIndex
        }
        let remainder = lower[searchRange]
        var digits = ""
        for ch in remainder {
            if ch.isNumber {
                digits.append(ch)
            } else if !digits.isEmpty {
                break
            }
        }
        return Int(digits)
    }

    static func extractYouTubeVideoID(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = (trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://"))
            ? trimmed
            : "https://\(trimmed)"
        guard let components = URLComponents(string: normalized),
              let host = components.host?.lowercased() else {
            return nil
        }

        if host == "youtu.be" || host == "www.youtu.be" {
            let id = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .split(separator: "/").first.map(String.init)
            return (id?.isEmpty == false) ? id : nil
        }

        if host.hasSuffix("youtube.com") {
            if components.path == "/watch" {
                let id = components.queryItems?.first(where: { $0.name == "v" })?.value
                return (id?.isEmpty == false) ? id : nil
            }
            if components.path.hasPrefix("/shorts/") {
                let id = components.path.dropFirst("/shorts/".count)
                    .split(separator: "/").first.map(String.init)
                return (id?.isEmpty == false) ? id : nil
            }
        }

        return nil
    }

    // MARK: - Pointer & Remote Actions

    private func sendPointer(_ text: String) {
        let gen = connectGeneration
        guard let task = pointerTask, pointerReady else {
            if status == .connected {
                reconnectPointerIfNeeded(generation: gen)
            }
            return
        }
        task.send(.string(text)) { [weak self] err in
            if err != nil {
                Task { @MainActor in
                    guard let self, gen == self.connectGeneration else { return }
                    self.reconnectPointerIfNeeded(generation: gen)
                }
            }
        }
    }

    func move(dx: Int, dy: Int, down: Bool = false) {
        guard dx != 0 || dy != 0 else { return }
        sendPointer("type:move\ndx:\(dx)\ndy:\(dy)\ndown:\(down ? 1 : 0)\n\n")
    }

    func click() {
        sendPointer("type:click\n\n")
    }

    func scroll(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        sendPointer("type:scroll\ndx:\(dx)\ndy:\(dy)\n\n")
    }

    func button(_ name: String) {
        // Route audio & media controls to their dedicated SSAP service URIs
        // (webOS pointer sockets ignore these on many TV models)
        switch name {
        case "VOLUMEUP":
            request(uri: "ssap://audio/volumeUp")
        case "VOLUMEDOWN":
            request(uri: "ssap://audio/volumeDown")
        case "MUTE":
            let nextMute = !isMuted
            isMuted = nextMute
            request(uri: "ssap://audio/setMute", payload: ["mute": nextMute])
        case "PLAY":
            request(uri: "ssap://media.controls/play")
        case "PAUSE":
            request(uri: "ssap://media.controls/pause")
        case "REWIND":
            request(uri: "ssap://media.controls/rewind")
        case "FASTFORWARD":
            request(uri: "ssap://media.controls/fastForward")
        case "STOP":
            request(uri: "ssap://media.controls/stop")
        default:
            sendPointer("type:button\nname:\(name)\n\n")
        }
    }

    // MARK: - Keyboard / IME Actions

    func insertText(_ text: String, replace: Bool = false) {
        guard !text.isEmpty else { return }
        request(uri: "ssap://com.webos.service.ime/insertText", payload: [
            "text": text,
            "replace": replace ? 1 : 0,
        ])
    }

    func deleteCharacters(_ count: Int = 1) {
        request(uri: "ssap://com.webos.service.ime/deleteCharacters", payload: [
            "count": count,
        ])
    }

    func sendEnterKey() {
        request(uri: "ssap://com.webos.service.ime/sendEnterKey", payload: [:])
    }

    static func validatedURLString(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return nil
        }

        let lower = trimmed.lowercased()
        let hasHTTPScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://")

        if !hasHTTPScheme {
            if trimmed.contains("://") {
                return nil
            }
            let slashIndex = trimmed.firstIndex(of: "/") ?? trimmed.endIndex
            let prefix = trimmed[..<slashIndex]
            if let colonIndex = prefix.firstIndex(of: ":") {
                let afterColon = prefix[prefix.index(after: colonIndex)...]
                guard !afterColon.isEmpty, afterColon.allSatisfy(\.isNumber) else {
                    return nil
                }
            }
        }

        let candidate = hasHTTPScheme ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }

        if host == "localhost" {
            return candidate
        }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else {
            return nil
        }

        let isIPv4 = labels.count == 4 && labels.allSatisfy { label in
            guard let byte = UInt8(label) else { return false }
            return String(byte) == String(label)
        }
        if isIPv4 {
            return candidate
        }

        let tld = labels.last!
        let isValidTLD = tld.count >= 2 && (tld.allSatisfy(\.isLetter) || tld.hasPrefix("xn--"))
        guard isValidTLD else {
            return nil
        }

        return candidate
    }

    func setVolume(_ level: Int) {
        let clamped = max(0, min(100, level))
        volume = clamped
        lastVolumeSentAt = .now
        request(uri: "ssap://audio/setVolume", payload: ["volume": clamped])
    }

    func beginVolumeDrag() {
        isDraggingVolume = true
    }

    func updateVolumeDuringDrag(_ level: Int) {
        let clamped = max(0, min(100, level))
        volume = clamped
        pendingVolume = clamped
        let minInterval: Duration = .milliseconds(160)
        let now = ContinuousClock.now

        if let last = lastVolumeSentAt {
            let elapsed = last.duration(to: now)
            if elapsed >= minInterval {
                volumeThrottleTask?.cancel()
                volumeThrottleTask = nil
                pendingVolume = nil
                lastVolumeSentAt = now
                request(uri: "ssap://audio/setVolume", payload: ["volume": clamped])
            } else if volumeThrottleTask == nil {
                let remaining = minInterval - elapsed
                volumeThrottleTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: remaining)
                    guard !Task.isCancelled, let self else { return }
                    self.volumeThrottleTask = nil
                    if let target = self.pendingVolume {
                        self.pendingVolume = nil
                        self.lastVolumeSentAt = .now
                        self.request(uri: "ssap://audio/setVolume", payload: ["volume": target])
                    }
                }
            }
        } else {
            pendingVolume = nil
            lastVolumeSentAt = now
            request(uri: "ssap://audio/setVolume", payload: ["volume": clamped])
        }
    }

    func adjustVolume(by step: Int) {
        guard let volume else {
            button(step > 0 ? "VOLUMEUP" : "VOLUMEDOWN")
            return
        }
        endVolumeDrag(finalLevel: volume + step)
    }

    func endVolumeDrag(finalLevel: Int) {
        let clamped = max(0, min(100, finalLevel))
        volumeThrottleTask?.cancel()
        volumeThrottleTask = nil
        pendingVolume = nil
        isDraggingVolume = false
        volume = clamped
        lastVolumeSentAt = .now
        request(uri: "ssap://audio/setVolume", payload: ["volume": clamped])
    }

    func setSoundOutput(_ output: String) {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        request(uri: "ssap://audio/changeSoundOutput", payload: ["output": trimmed]) { [weak self] msg in
            guard Self.isSSAPError(msg) else { return }
            let name = SoundOutput(rawValue: trimmed)?.title ?? trimmed
            self?.showNotice("Your TV couldn't switch to \(name). Check that it is connected.")
        }
    }

    func setPictureMode(_ mode: String) {
        let trimmed = mode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pictureMode = trimmed
        setSystemSettings(category: "picture", settings: ["pictureMode": trimmed])
    }

    func setBacklight(_ level: Int) {
        let clamped = max(0, min(100, level))
        backlight = clamped
        setSystemSettings(category: "picture", settings: ["backlight": clamped])
    }

    func setSoundMode(_ mode: String) {
        let trimmed = mode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        soundMode = trimmed
        setSystemSettings(category: "sound", settings: ["soundMode": trimmed])
    }

    private func setSystemSettings(category: String, settings: [String: Any]) {
        let payload: [String: Any] = [
            "category": category,
            "settings": settings,
        ]
        request(uri: "ssap://settings/setSystemSettings", payload: payload) { [weak self] msg in
            guard let self else { return }
            guard Self.isSSAPError(msg) else {
                self.confirmCurrentSettings(keys: Array(settings.keys))
                return
            }
            self.request(uri: "ssap://com.webos.settingsservice/setSystemSettings", payload: payload) { [weak self] fallback in
                guard let self else { return }
                guard Self.isSSAPError(fallback) else {
                    self.confirmCurrentSettings(keys: Array(settings.keys))
                    return
                }
                DiagnosticsLog.log("display", "TV refused \(settings.keys.sorted().joined(separator: ",")): \(msg["error"] as? String ?? "unknown")")
                self.restoreConfirmedSettings(keys: Array(settings.keys))
                if Self.isPermissionError(msg) {
                    self.markRefused(.settings)
                } else {
                    self.showNotice("Your TV didn't accept this setting.")
                }
            }
        }
    }

    func markRefused(_ feature: TVFeature) {
        setFeature(feature, isAvailable: false)
        showNotice(feature.refusalNotice)
    }

    private func checkFeatures() {
        for feature in TVFeature.allCases {
            feature.check(
                clientKey: clientKey ?? "",
                send: { [weak self] uri, payload, completion in
                    self?.request(uri: uri, payload: payload, completion: completion)
                },
                report: { [weak self] isAvailable in
                    self?.setFeature(feature, isAvailable: isAvailable)
                }
            )
        }
    }

    private func setFeature(_ feature: TVFeature, isAvailable: Bool) {
        guard features.set(feature, isAvailable: isAvailable) else { return }
        DiagnosticsLog.log("features", "\(feature.title) available=\(isAvailable)")
        onAvailabilityChanged?(ip, features.unavailable)
    }

    nonisolated static func isPermissionError(_ msg: [String: Any]) -> Bool {
        let error = (msg["error"] as? String ?? "").lowercased()
        return error.contains("401") || error.contains("permission")
    }

    private func confirmCurrentSettings(keys: [String]) {
        if keys.contains("pictureMode") { confirmedSettings.pictureMode = pictureMode }
        if keys.contains("backlight") { confirmedSettings.backlight = backlight }
        if keys.contains("soundMode") { confirmedSettings.soundMode = soundMode }
        if keys.contains("energySaving") { confirmedSettings.energySaving = energySaving }
    }

    private func restoreConfirmedSettings(keys: [String]) {
        if keys.contains("pictureMode") { pictureMode = confirmedSettings.pictureMode }
        if keys.contains("backlight") { backlight = confirmedSettings.backlight }
        if keys.contains("soundMode") { soundMode = confirmedSettings.soundMode }
        if keys.contains("energySaving") { energySaving = confirmedSettings.energySaving }
    }

    private func showNotice(_ message: String) {
        notice = message
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func fetchNetworkInfo(completion: @escaping (TVNetworkInfo) -> Void) {
        request(uri: "ssap://com.webos.service.connectionmanager/getinfo") { [weak self] infoMsg in
            guard let self else { return }
            let interfaces = infoMsg["payload"] as? [String: Any] ?? [:]
            self.request(uri: "ssap://com.webos.service.connectionmanager/getstatus") { [weak self] statusMsg in
                let status = statusMsg["payload"] as? [String: Any] ?? [:]
                let info = TVNetworkInfo.parse(interfaces: interfaces, status: status)
                self?.wakeOnWiFiDisabled = info.wakeOnWiFiDisabled
                completion(info)
            }
        }
    }

    func createToast(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        request(uri: "ssap://system.notifications/createToast", payload: ["message": trimmed])
    }

    @discardableResult
    func openURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if let videoId = Self.extractYouTubeVideoID(from: trimmed) {
            DiagnosticsLog.log("url", "Opening YouTube video \(videoId)")
            request(uri: "ssap://system.launcher/launch", payload: [
                "id": "youtube.leanback.v4",
                "params": [
                    "contentTarget": "https://www.youtube.com/tv#/watch?v=\(videoId)",
                ],
            ])
            return true
        }

        guard let urlString = Self.validatedURLString(from: trimmed) else {
            DiagnosticsLog.log("url", "Rejected invalid URL: \(DiagnosticsLog.redactURL(trimmed))")
            return false
        }
        DiagnosticsLog.log("url", "Opening URL: \(DiagnosticsLog.redactURL(urlString))")
        request(uri: "ssap://system.launcher/open", payload: ["target": urlString])
        return true
    }

    static let energySavingOptions = [
        "off", "min", "med", "max", "screen_off",
    ]

    static func parsePowerState(from msg: [String: Any]) -> (state: String, isScreenOff: Bool)? {
        guard !isSSAPError(msg),
              let payload = msg["payload"] as? [String: Any],
              let state = (payload["state"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !state.isEmpty else {
            return nil
        }
        let lower = state.lowercased()
        let off = lower.contains("screen off")
            || lower.contains("screen saver")
            || lower.contains("standby")
        return (state, off)
    }

    static func displaySettingsPayload(category: String, settings: [String: Any]) -> [String: Any] {
        [
            "category": category,
            "settings": settings,
        ]
    }

    static func isAsleep(powerPayload payload: [String: Any]) -> Bool {
        let state = (payload["state"] as? String ?? "").lowercased()
        let processing = (payload["processing"] as? String ?? "").lowercased()
        return state.contains("standby") || state.contains("suspend") || state.contains("power off")
            || processing.contains("suspend") || processing.contains("power off")
    }

    func subscribePowerState() {
        let legacyURI = "ssap://com.webos.service.tv.power/getPowerState"
        let modernURI = "ssap://com.webos.service.tvpower/power/getPowerState"
        let uri = (webOSMajorVersion ?? 20) < 5 ? legacyURI : modernURI
        subscribe(uri: uri) { [weak self] msg in
            guard let self, let parsed = Self.parsePowerState(from: msg) else { return }
            self.powerState = parsed.state
            self.isScreenOff = parsed.isScreenOff
            self.isAsleep = Self.isAsleep(powerPayload: msg["payload"] as? [String: Any] ?? [:])
            DiagnosticsLog.log("power", "TV powerState=\(parsed.state) isScreenOff=\(parsed.isScreenOff)")
        }
    }

    func setEnergySaving(_ level: String) {
        let trimmed = level.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return }
        energySaving = trimmed
        DiagnosticsLog.log("display", "Setting energySaving=\(trimmed)")
        setSystemSettings(category: "picture", settings: ["energySaving": trimmed])
    }

    func turnOffScreen() {
        setScreenPower(off: true)
    }

    func turnOnScreen() {
        setScreenPower(off: false)
    }

    func toggleScreen() {
        if isScreenOff {
            turnOnScreen()
        } else {
            turnOffScreen()
        }
    }

    private func setScreenPower(off: Bool) {
        let previous = isScreenOff
        isScreenOff = off
        let action = off ? "turnOffScreen" : "turnOnScreen"
        let payload: [String: Any] = ["standbyMode": "active"]
        let legacyURI = "ssap://com.webos.service.tv.power/\(action)"
        let modernURI = "ssap://com.webos.service.tvpower/power/\(action)"

        if let major = webOSMajorVersion, major < 5 {
            request(uri: legacyURI, payload: payload) { [weak self] msg in
                if Self.isSSAPError(msg) {
                    self?.isScreenOff = previous
                }
            }
            return
        }

        request(uri: modernURI, payload: payload) { [weak self] msg in
            guard let self else { return }
            if Self.isSSAPError(msg) {
                self.request(uri: legacyURI, payload: payload) { [weak self] fallbackMsg in
                    if Self.isSSAPError(fallbackMsg) {
                        self?.isScreenOff = previous
                        self?.showNotice("Your TV couldn't turn its screen \(off ? "off" : "on").")
                    }
                }
            }
        }
    }

    func powerOff() {
        isTurningOff = true
        turningOffTask?.cancel()
        turningOffTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            self.isTurningOff = false
            self.turningOffTask = nil
        }
        request(uri: "ssap://system/turnOff", payload: [:]) { [weak self] msg in
            guard !Self.isSSAPError(msg) else { return }
            self?.isAsleep = true
        }
    }

    @discardableResult
    func wake(macAddress: String) -> Bool {
        guard WakeOnLAN.send(macAddress: macAddress, ip: ip) else { return false }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.status != .connected || self.isAsleep else { return }
            self.connect()
        }
        return true
    }

    func showToast(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        request(
            uri: "ssap://system.notifications/createToast",
            payload: ["message": trimmed]
        )
    }

    func rebootTV() {
        request(uri: "ssap://system/reboot", payload: [:]) { [weak self] msg in
            guard let self else { return }
            if Self.isSSAPError(msg) {
                self.showToast("Reboot is not supported on this TV")
            }
        }
    }

    // MARK: - Client Key Persistence

    var clientKey: String? { loadClientKey(for: ip) }

    private func loadClientKey(for ip: String) -> String? {
        ClientKeyStore.shared.key(forIP: ip)
    }

    private func saveClientKey(_ key: String, for ip: String) {
        ClientKeyStore.shared.setKey(key, forIP: ip)
    }

    private func deleteClientKey(for ip: String) {
        ClientKeyStore.shared.removeKey(forIP: ip)
    }

    private static let registrationPayload: [String: Any] = [
        "forcePairing": false,
        "pairingType": "PROMPT",
        "manifest": [
            "manifestVersion": 1,
            "appVersion": "1.1",
            "permissions": [
                "LAUNCH", "LAUNCH_WEBAPP", "APP_TO_APP", "CLOSE",
                "TEST_OPEN", "TEST_PROTECTED", "CONTROL_AUDIO",
                "CONTROL_DISPLAY", "CONTROL_INPUT_JOYSTICK",
                "CONTROL_INPUT_MEDIA_RECORDING", "CONTROL_INPUT_MEDIA_PLAYBACK",
                "CONTROL_INPUT_TV", "CONTROL_POWER",
                "READ_APP_STATUS", "READ_CURRENT_CHANNEL",
                "READ_INPUT_DEVICE_LIST", "READ_NETWORK_STATE",
                "READ_RUNNING_APPS", "READ_TV_CHANNEL_LIST",
                "WRITE_NOTIFICATION_TOAST", "READ_POWER_STATE",
                "READ_COUNTRY_INFO", "CONTROL_INPUT_TEXT",
                "CONTROL_MOUSE_AND_KEYBOARD", "READ_INSTALLED_APPS",
                "READ_SETTINGS", "WRITE_SETTINGS", "CONTROL_TV_SCREEN",
            ],
        ] as [String: Any],
    ]
}

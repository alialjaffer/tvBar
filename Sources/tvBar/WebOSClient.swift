import AppKit
import Foundation
import Observation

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

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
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
    var apps: [TVApp] = []
    var inputs: [TVInput] = []
    var foregroundAppId: String?
    var errorMessage: String?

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
    private var reconnectAttempt = 0
    private var pointerReconnecting = false
    private var intentionalDisconnect = false
    private var wakeObserver: NSObjectProtocol?

    init() {
        self.ip = UserDefaults.standard.string(forKey: "tvbar.lastIP") ?? "192.168.8.182"
        self.wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.connect()
            }
        }
    }

    func connect(to newIP: String? = nil) {
        if let newIP {
            ip = newIP.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !ip.isEmpty else { return }

        intentionalDisconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        tearDownSockets()

        connectGeneration += 1
        let gen = connectGeneration
        status = .connecting
        errorMessage = nil

        let urls = [
            URL(string: "wss://\(ip):3001")!,
            URL(string: "ws://\(ip):3000")!,
        ]

        Task {
            await tryConnect(urls: urls, index: 0, generation: gen)
        }
    }

    func disconnect() {
        intentionalDisconnect = true
        reconnectTask?.cancel()
        reconnectTask = nil
        tearDownSockets()
        status = .disconnected
        errorMessage = nil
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
        keyboardFocused = false
        foregroundAppId = nil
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
        if !intentionalDisconnect {
            status = .connecting
            errorMessage = nil
            scheduleReconnect()
        } else {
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
            if payload["pairingType"] as? String == "PROMPT" {
                status = .pairing
                errorMessage = nil
            }
            return
        }

        if type == "registered" {
            if let key = payload["client-key"] as? String, !key.isEmpty {
                saveClientKey(key, for: ip)
            }
            status = .connected
            errorMessage = nil
            let gen = connectGeneration
            setupPointerSocket(generation: gen)
            subscribeKeyboard()
            subscribeAudio()
            fetchLaunchPoints()
            fetchInputs()
            subscribeForegroundApp()
            startKeepalive(generation: gen)
            return
        }

        if type == "error", id == "register_0" {
            status = .error
            errorMessage = msg["error"] as? String ?? "Pairing rejected"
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
        if let saved = loadClientKey(for: ip) {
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

    func subscribe(uri: String, onEvent: @escaping ([String: Any]) -> Void) {
        reqCounter += 1
        let id = "sub_\(reqCounter)"
        callbacks[id] = (true, onEvent)
        sendJSON([
            "id": id,
            "type": "subscribe",
            "uri": uri,
        ])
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
                if let volume = volStatus["volume"] as? Int {
                    self.volume = volume
                }
            } else {
                if let muted = payload["muted"] as? Bool {
                    self.isMuted = muted
                }
                if let volume = payload["volume"] as? Int {
                    self.volume = volume
                }
            }
        }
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

    func powerOff() {
        request(uri: "ssap://system/turnOff", payload: [:])
    }

    // MARK: - Client Key Persistence

    private func loadClientKey(for ip: String) -> String? {
        if let dict = UserDefaults.standard.dictionary(forKey: "tvbar.clientKeys") as? [String: String],
           let key = dict[ip] {
            return key
        }
        let legacyURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("webos-kb/.client-keys.json")
        if let data = try? Data(contentsOf: legacyURL),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String],
           let key = dict[ip] {
            saveClientKey(key, for: ip)
            return key
        }
        return nil
    }

    private func saveClientKey(_ key: String, for ip: String) {
        var dict = UserDefaults.standard.dictionary(forKey: "tvbar.clientKeys") as? [String: String] ?? [:]
        dict[ip] = key
        UserDefaults.standard.set(dict, forKey: "tvbar.clientKeys")
    }

    private static let registrationPayload: [String: Any] = [
        "forcePairing": false,
        "pairingType": "PROMPT",
        "manifest": [
            "manifestVersion": 1,
            "appVersion": "1.1",
            "signed": [
                "created": "20140509",
                "appId": "com.lge.test",
                "vendorId": "com.lge",
                "localizedAppNames": [
                    "": "tvBar Remote",
                    "ko-KR": "리모컨 앱",
                    "zxx-XX": "ЛГ Rэмotэ AПП",
                ],
                "localizedVendorNames": ["": "LG Electronics"],
                "permissions": [
                    "TEST_SECURE", "CONTROL_INPUT_TEXT", "CONTROL_MOUSE_AND_KEYBOARD",
                    "READ_INSTALLED_APPS", "READ_LGE_SDX", "READ_NOTIFICATIONS",
                    "SEARCH", "WRITE_SETTINGS", "WRITE_NOTIFICATION_ALERT",
                    "CONTROL_POWER", "READ_CURRENT_CHANNEL", "READ_RUNNING_APPS",
                    "READ_UPDATE_INFO", "UPDATE_FROM_REMOTE_APP",
                    "READ_LGE_TV_INPUT_EVENTS", "READ_TV_CURRENT_TIME",
                ],
                "serial": "2f930e2d2cfe083771f68e4fe7bb07",
            ] as [String: Any],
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
            ],
            "signatures": [
                [
                    "signatureVersion": 1,
                    "signature": "eyJhbGdvcml0aG0iOiJSU0EtU0hBMjU2Iiwia2V5SWQiOiJ0ZXN0LXNpZ25pbmctY2VydCIsInNpZ25hdHVyZVZlcnNpb24iOjF9.hrVRgjcwXVvE2OOSpDZ58hR+59aFNwYDyjQgKk3auukd7pcegmE2CzPCa0bJ0ZsRAcKkCTJrWo5iDzNhMBWRyaMOv5zWSrthlf7G128qvIlpMT0YNY+n/FaOHE73uLrS/g7swl3/qH/BGFG2Hu4RlL48eb3lLKqTt2xKHdCs6Cd4RMfJPYnzgvI4BNrFUKsjkcu+WD4OO2A27Pq1n50cMchmcaXadJhGrOqH5YmHdOCj5NSHzJYrsW0HPlpuAx/ECMeIZYDh6RMqaFM2DXzdKX9NmmyqzJ3o/0lkk/N97gfVRLW5hA29yeAwaCViZNCP8iC9aO0q9fQojoa7NQnAtw==",
                ] as [String: Any],
            ],
        ] as [String: Any],
    ]
}

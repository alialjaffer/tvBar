import Darwin
import Foundation

// MARK: - Models & Config Store

struct SavedTV: Codable, Equatable, Sendable {
    let id: String
    var name: String
    var ip: String
    var macAddress: String?
    var lastConnected: Date?
    var macInputId: String?
}

struct TVConfigStore: Sendable {
    static let appSuiteName = "com.tvbar.app"
    static let lastIPKey = "tvbar.lastIP"
    static let clientKeysKey = "tvbar.clientKeys"
    static let savedTVsKey = "tvbar.savedTVs"

    private func defaultStores() -> [UserDefaults] {
        var stores: [UserDefaults] = []
        if let appDefaults = UserDefaults(suiteName: Self.appSuiteName) {
            stores.append(appDefaults)
        }
        stores.append(.standard)
        return stores
    }

    func loadSavedTVs() -> [SavedTV] {
        for defaults in defaultStores() {
            if let data = defaults.data(forKey: Self.savedTVsKey),
               let decoded = try? JSONDecoder().decode([SavedTV].self, from: data),
               !decoded.isEmpty {
                return decoded
            }
        }
        if let ip = loadLastIP() {
            return [SavedTV(id: ip, name: "LG TV (\(ip))", ip: ip, macAddress: nil, lastConnected: nil, macInputId: nil)]
        }
        return []
    }

    func loadLastIP() -> String? {
        for defaults in defaultStores() {
            if let ip = defaults.string(forKey: Self.lastIPKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !ip.isEmpty {
                return ip
            }
        }
        for defaults in defaultStores() {
            if let data = defaults.data(forKey: Self.savedTVsKey),
               let decoded = try? JSONDecoder().decode([SavedTV].self, from: data),
               let firstIP = decoded.first?.ip.trimmingCharacters(in: .whitespacesAndNewlines),
               !firstIP.isEmpty {
                return firstIP
            }
        }
        return nil
    }

    func loadMAC(for ip: String) -> String? {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return nil }
        for defaults in defaultStores() {
            if let data = defaults.data(forKey: Self.savedTVsKey),
               let decoded = try? JSONDecoder().decode([SavedTV].self, from: data),
               let match = decoded.first(where: { $0.ip == trimmedIP }),
               let mac = match.macAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
               !mac.isEmpty {
                return mac
            }
        }
        return nil
    }

    func loadClientKey(for ip: String) -> String? {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return nil }

        for defaults in defaultStores() {
            if let dict = defaults.dictionary(forKey: Self.clientKeysKey) as? [String: String],
               let key = dict[trimmedIP], !key.isEmpty {
                return key
            }
        }

        let legacyURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("webos-kb/.client-keys.json")
        if let data = try? Data(contentsOf: legacyURL),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String],
           let key = dict[trimmedIP], !key.isEmpty {
            return key
        }
        return nil
    }

    func saveClientKey(_ key: String, for ip: String) {
        let defaults = UserDefaults(suiteName: Self.appSuiteName) ?? .standard
        var dict = defaults.dictionary(forKey: Self.clientKeysKey) as? [String: String] ?? [:]
        dict[ip] = key
        defaults.set(dict, forKey: Self.clientKeysKey)
    }
}

// MARK: - Errors & Output Helpers

enum CLIError: Error, CustomStringConvertible {
    case usage(String)
    case missingIP
    case missingMAC(String)
    case connectionFailed(String)
    case pairingRejected(String)
    case ssapError(String)
    case wolFailed(String)

    var description: String {
        switch self {
        case .usage(let msg): return msg
        case .missingIP: return "No TV IP found. Pass --ip <ip> or connect in tvBar first."
        case .missingMAC(let ip): return "No saved MAC address for \(ip). Connect in tvBar once or pass --mac <AA:BB:CC:DD:EE:FF>."
        case .connectionFailed(let msg): return msg
        case .pairingRejected(let msg): return "Pairing rejected: \(msg)"
        case .ssapError(let msg): return "TV error: \(msg)"
        case .wolFailed(let msg): return msg
        }
    }
}

func printErr(_ message: String) {
    fputs("Error: \(message)\n", stderr)
    fflush(stderr)
}

// MARK: - Sendable JSON Value

enum JSONValue: Sendable {
    case string(String)
    case int(Int)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])

    func toFoundation() -> Any {
        switch self {
        case .string(let s): return s
        case .int(let i): return i
        case .bool(let b): return b
        case .array(let a): return a.map { $0.toFoundation() }
        case .object(let o): return o.mapValues { $0.toFoundation() }
        }
    }
}

// MARK: - Wake-on-LAN

enum CLIWakeOnLAN {
    private static let broadcastPorts: [UInt16] = [9, 7]
    private static let magicPacketSize = 102

    static func send(macAddress: String, ip: String?) -> Bool {
        guard let macBytes = parseMACBytes(macAddress), macBytes.count == 6 else {
            return false
        }

        var packet = [UInt8](repeating: 0xFF, count: 6)
        packet.reserveCapacity(magicPacketSize)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }

        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        var broadcastEnabled: Int32 = 1
        guard Darwin.setsockopt(
            fd,
            SOL_SOCKET,
            SO_BROADCAST,
            &broadcastEnabled,
            socklen_t(MemoryLayout<Int32>.size)
        ) == 0 else {
            return false
        }

        let targets = broadcastTargets(forIP: ip)
        var sentAny = false
        for targetAddr in targets {
            for port in broadcastPorts {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                address.sin_addr = targetAddr

                let sent = packet.withUnsafeBytes { rawBuffer -> Int in
                    guard let baseAddress = rawBuffer.baseAddress else { return -1 }
                    return withUnsafePointer(to: &address) { addrPtr in
                        addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                            Darwin.sendto(
                                fd,
                                baseAddress,
                                rawBuffer.count,
                                0,
                                sockAddrPtr,
                                socklen_t(MemoryLayout<sockaddr_in>.size)
                            )
                        }
                    }
                }
                if sent == magicPacketSize {
                    sentAny = true
                }
            }
        }
        return sentAny
    }

    private static func broadcastTargets(forIP ip: String?) -> [in_addr] {
        var targets: [in_addr] = [in_addr(s_addr: 0xFFFF_FFFF)]
        guard let ip = ip?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ip.isEmpty else {
            return targets
        }

        var targetAddr = in_addr()
        guard Darwin.inet_pton(AF_INET, ip, &targetAddr) == 1 else {
            return targets
        }

        let targetHost = UInt32(bigEndian: targetAddr.s_addr)
        var directedBroadcast = matchingSubnetBroadcast(forTargetHost: targetHost)
        if directedBroadcast == nil {
            let fallbackHost = (targetHost & 0xFFFF_FF00) | 0x0000_00FF
            directedBroadcast = in_addr(s_addr: fallbackHost.bigEndian)
        }
        if let directedBroadcast,
           directedBroadcast.s_addr != 0,
           directedBroadcast.s_addr != 0xFFFF_FFFF {
            targets.append(directedBroadcast)
        }
        return targets
    }

    private static func matchingSubnetBroadcast(forTargetHost targetHost: UInt32) -> in_addr? {
        var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
        guard Darwin.getifaddrs(&ifaddrsPtr) == 0, let firstAddr = ifaddrsPtr else {
            return nil
        }
        defer { Darwin.freeifaddrs(firstAddr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addrPtr = current.pointee.ifa_addr,
                  addrPtr.pointee.sa_family == sa_family_t(AF_INET),
                  let netmaskPtr = current.pointee.ifa_netmask,
                  netmaskPtr.pointee.sa_family == sa_family_t(AF_INET) else {
                continue
            }

            let ifaceIP = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            let netmask = netmaskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }

            guard netmask != 0, (targetHost & netmask) == (ifaceIP & netmask) else {
                continue
            }

            if (flags & IFF_BROADCAST) != 0,
               let dstPtr = current.pointee.ifa_dstaddr,
               dstPtr.pointee.sa_family == sa_family_t(AF_INET) {
                let dstAddr = dstPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    $0.pointee.sin_addr
                }
                if dstAddr.s_addr != 0 && dstAddr.s_addr != 0xFFFF_FFFF {
                    return dstAddr
                }
            }

            let computedHost = (ifaceIP & netmask) | ~netmask
            let computed = in_addr(s_addr: computedHost.bigEndian)
            if computed.s_addr != 0 && computed.s_addr != 0xFFFF_FFFF {
                return computed
            }
        }
        return nil
    }

    private static func parseMACBytes(_ macAddress: String) -> [UInt8]? {
        let trimmed = macAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator: Character
        if trimmed.contains(":") && !trimmed.contains("-") {
            separator = ":"
        } else if trimmed.contains("-") && !trimmed.contains(":") {
            separator = "-"
        } else {
            return nil
        }

        let parts = trimmed.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count == 6 else { return nil }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        for part in parts {
            guard (1...2).contains(part.count),
                  part.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  let byte = UInt8(part, radix: 16) else {
                return nil
            }
            bytes.append(byte)
        }
        return bytes
    }
}

// MARK: - WebSocket Handshake Delegate

private final class TrustAllWebSocketDelegate: NSObject, URLSessionDelegate, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var finished = false

    func waitForOpen(timeoutSeconds: Double) async -> Bool {
        await withCheckedContinuation { cont in
            lock.lock()
            if finished {
                lock.unlock()
                cont.resume(returning: false)
                return
            }
            continuation = cont
            lock.unlock()

            Task.detached { [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                self?.finish(opened: false)
            }
        }
    }

    private func finish(opened: Bool) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: opened)
    }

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
        finish(opened: true)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        finish(opened: false)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if error != nil {
            finish(opened: false)
        }
    }
}

// MARK: - SSAP Client

actor SSAPCLIClient {
    private let ip: String
    private let store: TVConfigStore
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var reqCounter = 0

    init(ip: String, store: TVConfigStore) {
        self.ip = ip
        self.store = store
    }

    func connectAndRegister() async throws {
        let urls = [
            URL(string: "wss://\(ip):3001")!,
            URL(string: "ws://\(ip):3000")!,
        ]

        var connectedTask: URLSessionWebSocketTask?
        var connectedSession: URLSession?

        for url in urls {
            let delegate = TrustAllWebSocketDelegate()
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 6
            config.timeoutIntervalForResource = 6
            config.waitsForConnectivity = false
            let urlSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            let wsTask = urlSession.webSocketTask(with: url)
            wsTask.resume()

            if await delegate.waitForOpen(timeoutSeconds: 2.5) {
                connectedTask = wsTask
                connectedSession = urlSession
                break
            } else {
                wsTask.cancel(with: .goingAway, reason: nil)
                urlSession.invalidateAndCancel()
            }
        }

        guard let wsTask = connectedTask, let urlSession = connectedSession else {
            throw CLIError.connectionFailed("Could not connect to LG TV at \(ip) (ports 3001/3000).")
        }

        self.task = wsTask
        self.session = urlSession

        var payload = Self.registrationPayload()
        if let savedKey = store.loadClientKey(for: ip) {
            payload["client-key"] = savedKey
        }

        try await sendRawJSON([
            "type": "register",
            "id": "register_0",
            "payload": payload,
        ])

        while true {
            let msg = try await receiveJSON()
            let type = msg["type"] as? String ?? ""
            let id = msg["id"] as? String ?? ""
            let msgPayload = msg["payload"] as? [String: Any] ?? [:]

            if type == "registered" {
                if let key = msgPayload["client-key"] as? String, !key.isEmpty {
                    store.saveClientKey(key, for: ip)
                }
                return
            }

            if type == "response", id == "register_0" {
                let pairingType = msgPayload["pairingType"] as? String ?? ""
                if pairingType == "PROMPT" || pairingType == "PIN" {
                    fputs("Waiting for pairing confirmation on TV (\(ip))...\n", stderr)
                    fflush(stderr)
                }
                continue
            }

            if type == "error", id == "register_0" {
                let err = msg["error"] as? String ?? "Unknown pairing error"
                throw CLIError.pairingRejected(err)
            }
        }
    }

    func close() {
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    @discardableResult
    func request(uri: String, payload: [String: JSONValue] = [:]) async throws -> [String: String] {
        let raw = try await requestRaw(uri: uri, payload: payload)
        if Self.isSSAPError(raw) {
            let errText = (raw["error"] as? String)
                ?? ((raw["payload"] as? [String: Any])?["errorText"] as? String)
                ?? "SSAP request failed for \(uri)"
            throw CLIError.ssapError(errText)
        }
        var summary: [String: String] = [:]
        if let respPayload = raw["payload"] as? [String: Any] {
            for (k, v) in respPayload {
                summary[k] = "\(v)"
            }
        }
        return summary
    }

    func setScreenPower(off: Bool) async throws {
        let action = off ? "turnOffScreen" : "turnOnScreen"
        let payload: [String: JSONValue] = ["standbyMode": .string("active")]
        let modernURI = "ssap://com.webos.service.tvpower/power/\(action)"
        let legacyURI = "ssap://com.webos.service.tv.power/\(action)"

        let first = try await requestRaw(uri: modernURI, payload: payload)
        if Self.isSSAPError(first) {
            let fallback = try await requestRaw(uri: legacyURI, payload: payload)
            if Self.isSSAPError(fallback) {
                let errText = (fallback["error"] as? String)
                    ?? ((fallback["payload"] as? [String: Any])?["errorText"] as? String)
                    ?? "Screen power command failed"
                throw CLIError.ssapError(errText)
            }
        }
    }

    func toggleMute() async throws -> Bool {
        let volResp = try await requestRaw(uri: "ssap://audio/getVolume", payload: [:])
        var currentlyMuted = false
        if let payload = volResp["payload"] as? [String: Any] {
            if let volStatus = payload["volumeStatus"] as? [String: Any],
               let muted = volStatus["muteStatus"] as? Bool {
                currentlyMuted = muted
            } else if let muted = payload["muted"] as? Bool {
                currentlyMuted = muted
            }
        }
        let nextMute = !currentlyMuted
        _ = try await request(uri: "ssap://audio/setMute", payload: ["mute": .bool(nextMute)])
        return nextMute
    }

    func sendPointerButton(_ buttonName: String) async throws {
        let resp = try await requestRaw(
            uri: "ssap://com.webos.service.networkinput/getPointerInputSocket",
            payload: [:]
        )
        if Self.isSSAPError(resp) {
            throw CLIError.ssapError(resp["error"] as? String ?? "Failed to acquire pointer input socket")
        }
        guard let payload = resp["payload"] as? [String: Any],
              let socketPath = payload["socketPath"] as? String,
              let url = URL(string: socketPath) else {
            throw CLIError.ssapError("TV did not return a valid pointer socketPath")
        }

        let delegate = TrustAllWebSocketDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 5
        config.waitsForConnectivity = false
        let ptrSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let ptrTask = ptrSession.webSocketTask(with: url)
        ptrTask.resume()

        defer {
            ptrTask.cancel(with: .normalClosure, reason: nil)
            ptrSession.invalidateAndCancel()
        }

        guard await delegate.waitForOpen(timeoutSeconds: 2.5) else {
            throw CLIError.connectionFailed("Could not open pointer input socket at \(socketPath)")
        }

        try await ptrTask.send(.string("type:button\nname:\(buttonName)\n\n"))
        try? await Task.sleep(for: .milliseconds(100))
    }

    private func requestRaw(uri: String, payload: [String: JSONValue]) async throws -> [String: Any] {
        reqCounter += 1
        let reqID = "req_\(reqCounter)"
        let foundationPayload = payload.mapValues { $0.toFoundation() }
        try await sendRawJSON([
            "id": reqID,
            "type": "request",
            "uri": uri,
            "payload": foundationPayload,
        ])

        while true {
            let msg = try await receiveJSON()
            if (msg["id"] as? String) == reqID {
                return msg
            }
        }
    }

    private func sendRawJSON(_ obj: [String: Any]) async throws {
        guard let task else {
            throw CLIError.connectionFailed("WebSocket is not connected")
        }
        let data = try JSONSerialization.data(withJSONObject: obj)
        guard let text = String(data: data, encoding: .utf8) else {
            throw CLIError.ssapError("Failed to encode SSAP JSON")
        }
        try await task.send(.string(text))
    }

    private func receiveJSON() async throws -> [String: Any] {
        guard let task else {
            throw CLIError.connectionFailed("WebSocket is not connected")
        }
        let message = try await task.receive()
        let data: Data
        switch message {
        case .string(let text):
            data = Data(text.utf8)
        case .data(let rawData):
            data = rawData
        @unknown default:
            throw CLIError.ssapError("Unsupported WebSocket frame")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CLIError.ssapError("Malformed JSON response from TV")
        }
        return obj
    }

    private static func isSSAPError(_ msg: [String: Any]) -> Bool {
        if msg["type"] as? String == "error" { return true }
        if let payload = msg["payload"] as? [String: Any],
           let rv = payload["returnValue"] as? Bool, !rv {
            return true
        }
        return false
    }

    private static func registrationPayload() -> [String: Any] {
        [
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
                ],
            ] as [String: Any],
        ]
    }
}

// MARK: - URL / YouTube Helpers

func extractYouTubeVideoID(from raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let lower = trimmed.lowercased()
    let normalized = (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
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

func looksLikeWebURL(_ raw: String) -> Bool {
    let lower = raw.lowercased()
    if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
        return true
    }
    return raw.contains("/")
}

// MARK: - Argument Parsing & Usage

struct ParsedArgs: Sendable {
    var ipOverride: String?
    var macOverride: String?
    var command: String
    var rest: [String]
}

func printUsage() {
    let usage = """
    tvbar — Companion CLI for tvBar (LG webOS TV control)

    Usage:
      tvbar [--ip <ip>] <command> [args...]

    Commands:
      status                            Print saved TVs and active IP
      wake [--mac <mac>]                Send Wake-on-LAN magic packet using saved MAC
      off                               Turn TV off (ssap://system/turnOff)
      screen-off                        Turn OLED/panel screen off (audio stays on)
      screen-on                         Turn screen back on
      vol <0-100|up|down|mute|unmute>   Control volume or mute
      key <NAME>                        Send remote key (HOME, BACK, UP, DOWN, LEFT, RIGHT, ENTER, PLAY, PAUSE, ...)
      open <app-id-or-url>              Launch webOS app ID or open URL / YouTube link
      type <text>                       Insert text into TV keyboard (IME)
      toast <message>                   Show toast notification on TV
      help                              Show this usage message

    Options:
      --ip <ip>                         Target TV IP (overrides saved tvBar IP)
      --mac <mac>                       MAC address override for wake
    """
    print(usage)
}

func parseArguments(_ args: [String]) throws -> ParsedArgs {
    var ipOverride: String?
    var macOverride: String?
    var positional: [String] = []

    var i = 0
    while i < args.count {
        let arg = args[i]
        if arg == "--ip" {
            guard i + 1 < args.count else {
                throw CLIError.usage("Missing value for --ip")
            }
            ipOverride = args[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            i += 2
        } else if arg.hasPrefix("--ip=") {
            let value = String(arg.dropFirst("--ip=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw CLIError.usage("Missing value for --ip") }
            ipOverride = value
            i += 1
        } else if arg == "--mac" {
            guard i + 1 < args.count else {
                throw CLIError.usage("Missing value for --mac")
            }
            macOverride = args[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            i += 2
        } else if arg.hasPrefix("--mac=") {
            let value = String(arg.dropFirst("--mac=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw CLIError.usage("Missing value for --mac") }
            macOverride = value
            i += 1
        } else {
            positional.append(arg)
            i += 1
        }
    }

    guard let command = positional.first else {
        return ParsedArgs(ipOverride: ipOverride, macOverride: macOverride, command: "help", rest: [])
    }

    return ParsedArgs(
        ipOverride: ipOverride,
        macOverride: macOverride,
        command: command.lowercased(),
        rest: Array(positional.dropFirst())
    )
}

// MARK: - Command Execution

func resolveIP(override: String?, store: TVConfigStore) throws -> String {
    if let override, !override.isEmpty {
        return override
    }
    if let saved = store.loadLastIP(), !saved.isEmpty {
        return saved
    }
    throw CLIError.missingIP
}

func runCLI() async -> Int32 {
    let store = TVConfigStore()
    let rawArgs = Array(CommandLine.arguments.dropFirst())

    do {
        let parsed = try parseArguments(rawArgs)

        switch parsed.command {
        case "help", "-h", "--help":
            printUsage()
            return 0

        case "status":
            let activeIP = parsed.ipOverride ?? store.loadLastIP()
            let savedTVs = store.loadSavedTVs()
            print("Active IP: \(activeIP ?? "(none)")")
            if savedTVs.isEmpty {
                print("Saved TVs: (none)")
            } else {
                print("Saved TVs:")
                for tv in savedTVs {
                    let marker = (tv.ip == activeIP) ? "*" : " "
                    let macPart = tv.macAddress.map { "  MAC: \($0)" } ?? ""
                    let keyPart = store.loadClientKey(for: tv.ip) != nil ? "  [paired]" : ""
                    print(" \(marker) \(tv.name) — \(tv.ip)\(macPart)\(keyPart)")
                }
            }
            return 0

        case "wake":
            let ip = parsed.ipOverride ?? store.loadLastIP()
            let mac = parsed.macOverride ?? (ip.flatMap { store.loadMAC(for: $0) })
            guard let mac, !mac.isEmpty else {
                throw CLIError.missingMAC(ip ?? "unknown TV")
            }
            guard CLIWakeOnLAN.send(macAddress: mac, ip: ip) else {
                throw CLIError.wolFailed("Failed to send Wake-on-LAN packet to \(mac)")
            }
            print("Sent Wake-on-LAN packet to \(mac)" + (ip.map { " (\($0))" } ?? ""))
            return 0

        case "off", "screen-off", "screen-on", "vol", "key", "open", "type", "toast":
            let ip = try resolveIP(override: parsed.ipOverride, store: store)
            let client = SSAPCLIClient(ip: ip, store: store)
            try await client.connectAndRegister()
            defer { Task { await client.close() } }

            switch parsed.command {
            case "off":
                _ = try await client.request(uri: "ssap://system/turnOff")
                print("Turned off \(ip)")

            case "screen-off":
                try await client.setScreenPower(off: true)
                print("Turned screen off on \(ip)")

            case "screen-on":
                try await client.setScreenPower(off: false)
                print("Turned screen on on \(ip)")

            case "vol":
                guard let arg = parsed.rest.first?.lowercased() else {
                    throw CLIError.usage("Usage: tvbar vol <0-100|up|down|mute|unmute>")
                }
                switch arg {
                case "up":
                    _ = try await client.request(uri: "ssap://audio/volumeUp")
                    print("Volume up")
                case "down":
                    _ = try await client.request(uri: "ssap://audio/volumeDown")
                    print("Volume down")
                case "mute":
                    _ = try await client.request(uri: "ssap://audio/setMute", payload: ["mute": .bool(true)])
                    print("Muted")
                case "unmute":
                    _ = try await client.request(uri: "ssap://audio/setMute", payload: ["mute": .bool(false)])
                    print("Unmuted")
                default:
                    guard let level = Int(arg) else {
                        throw CLIError.usage("Invalid volume argument '\(arg)'. Expected 0-100, up, down, mute, or unmute.")
                    }
                    let clamped = max(0, min(100, level))
                    _ = try await client.request(uri: "ssap://audio/setVolume", payload: ["volume": .int(clamped)])
                    print("Volume set to \(clamped)")
                }

            case "key":
                guard let rawKey = parsed.rest.first, !rawKey.isEmpty else {
                    throw CLIError.usage("Usage: tvbar key <HOME|BACK|UP|DOWN|LEFT|RIGHT|ENTER|PLAY|PAUSE|...>")
                }
                let key = rawKey.uppercased()
                switch key {
                case "VOLUMEUP":
                    _ = try await client.request(uri: "ssap://audio/volumeUp")
                case "VOLUMEDOWN":
                    _ = try await client.request(uri: "ssap://audio/volumeDown")
                case "MUTE":
                    _ = try await client.toggleMute()
                case "PLAY":
                    _ = try await client.request(uri: "ssap://media.controls/play")
                case "PAUSE":
                    _ = try await client.request(uri: "ssap://media.controls/pause")
                case "STOP":
                    _ = try await client.request(uri: "ssap://media.controls/stop")
                case "REWIND":
                    _ = try await client.request(uri: "ssap://media.controls/rewind")
                case "FASTFORWARD":
                    _ = try await client.request(uri: "ssap://media.controls/fastForward")
                default:
                    try await client.sendPointerButton(key)
                }
                print("Sent key \(key)")

            case "open":
                let target = parsed.rest.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !target.isEmpty else {
                    throw CLIError.usage("Usage: tvbar open <app-id-or-url>")
                }
                if let videoID = extractYouTubeVideoID(from: target) {
                    _ = try await client.request(
                        uri: "ssap://system.launcher/launch",
                        payload: [
                            "id": .string("youtube.leanback.v4"),
                            "params": .object([
                                "contentTarget": .string("https://www.youtube.com/tv#/watch?v=\(videoID)"),
                            ]),
                        ]
                    )
                    print("Opened YouTube video \(videoID)")
                } else if looksLikeWebURL(target) {
                    let lower = target.lowercased()
                    let urlString = (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
                        ? target
                        : "https://\(target)"
                    _ = try await client.request(
                        uri: "ssap://system.launcher/open",
                        payload: ["target": .string(urlString)]
                    )
                    print("Opened URL \(urlString)")
                } else {
                    _ = try await client.request(
                        uri: "ssap://system.launcher/launch",
                        payload: ["id": .string(target)]
                    )
                    print("Launched app \(target)")
                }

            case "type":
                let text = parsed.rest.joined(separator: " ")
                guard !text.isEmpty else {
                    throw CLIError.usage("Usage: tvbar type <text>")
                }
                _ = try await client.request(
                    uri: "ssap://com.webos.service.ime/insertText",
                    payload: [
                        "text": .string(text),
                        "replace": .int(0),
                    ]
                )
                print("Typed text")

            case "toast":
                let message = parsed.rest.joined(separator: " ")
                guard !message.isEmpty else {
                    throw CLIError.usage("Usage: tvbar toast <message>")
                }
                _ = try await client.request(
                    uri: "ssap://system.notifications/createToast",
                    payload: ["message": .string(message)]
                )
                print("Sent toast")

            default:
                break
            }

            await client.close()
            return 0

        default:
            throw CLIError.usage("Unknown command '\(parsed.command)'. Run 'tvbar help' for usage.")
        }
    } catch {
        printErr("\(error)")
        return 1
    }
}

// MARK: - Entry Point (6-second global watchdog)

let watchdog = Task.detached {
    try? await Task.sleep(for: .seconds(6))
    guard !Task.isCancelled else { return }
    printErr("Timed out after 6 seconds.")
    Darwin.exit(1)
}

let exitCode = await runCLI()
watchdog.cancel()
fflush(stdout)
fflush(stderr)
Darwin.exit(exitCode)

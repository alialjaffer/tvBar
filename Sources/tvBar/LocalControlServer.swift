import Foundation
import Network
import Observation

enum LocalControlCommand: Equatable, Sendable {
    case openURL(String)
    case screenOff
    case screenOn
    case switchToMacInput
    case switchInput(String)
    case setVolume(Int)
    case button(String)
    case toast(String)

    var logDescription: String {
        switch self {
        case .openURL(let url):
            return "openURL(\(DiagnosticsLog.redactURL(url)))"
        case .screenOff:
            return "screenOff"
        case .screenOn:
            return "screenOn"
        case .switchToMacInput:
            return "switchToMacInput"
        case .switchInput(let id):
            return "switchInput(\(id))"
        case .setVolume(let level):
            return "setVolume(\(level))"
        case .button(let name):
            return "button(\(name))"
        case .toast:
            return "toast"
        }
    }

    @MainActor
    static func parse(url: URL) -> LocalControlCommand? {
        guard url.scheme?.lowercased() == "tvbar",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let host = (components.host ?? "").lowercased()
        let pathParts = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0) }
        let queryValue: (String) -> String? = { name in
            components.queryItems?.first(where: { $0.name.lowercased() == name })?.value
        }

        switch host {
        case "open":
            guard let raw = queryValue("url"),
                  let validated = WebOSClient.validatedURLString(from: raw) else {
                return nil
            }
            return .openURL(validated)

        case "screen":
            guard let state = pathParts.first?.lowercased() else { return nil }
            switch state {
            case "off": return .screenOff
            case "on": return .screenOn
            default: return nil
            }

        case "input":
            guard let id = pathParts.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else {
                return nil
            }
            return id.lowercased() == "mac" ? .switchToMacInput : .switchInput(id)

        case "volume":
            guard let raw = pathParts.first,
                  let level = Int(raw),
                  (0...100).contains(level) else {
                return nil
            }
            return .setVolume(level)

        case "button":
            guard let raw = pathParts.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                return nil
            }
            return .button(raw.uppercased())

        case "toast":
            guard let msg = queryValue("msg")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !msg.isEmpty else {
                return nil
            }
            return .toast(msg)

        default:
            return nil
        }
    }

    @MainActor
    static func parseJSON(_ data: Data) -> LocalControlCommand? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawCmd = (obj["cmd"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawCmd.isEmpty else {
            return nil
        }

        switch rawCmd {
        case "open":
            guard let rawURL = obj["url"] as? String,
                  let validated = WebOSClient.validatedURLString(from: rawURL) else {
                return nil
            }
            return .openURL(validated)

        case "screen/off":
            return .screenOff

        case "screen/on":
            return .screenOn

        case "screen":
            guard let state = (obj["state"] as? String)?.lowercased() else { return nil }
            switch state {
            case "off": return .screenOff
            case "on": return .screenOn
            default: return nil
            }

        case "input":
            guard let rawID = (obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawID.isEmpty else {
                return nil
            }
            return rawID.lowercased() == "mac" ? .switchToMacInput : .switchInput(rawID)

        case "volume":
            let level = (obj["level"] as? Int) ?? (obj["value"] as? Int)
            guard let level, (0...100).contains(level) else { return nil }
            return .setVolume(level)

        case "button":
            guard let name = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else {
                return nil
            }
            return .button(name.uppercased())

        case "toast":
            let msg = ((obj["msg"] as? String) ?? (obj["message"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let msg, !msg.isEmpty else { return nil }
            return .toast(msg)

        default:
            return nil
        }
    }
}

struct LocalControlHealth: Equatable, Sendable {
    let ok: Bool
    let status: String
    let connected: Bool
}

struct LocalControlHTTPResponse: Equatable, Sendable {
    let statusCode: Int
    let reasonPhrase: String
    let body: Data

    static func json(_ statusCode: Int, _ reasonPhrase: String, object: [String: Any]) -> LocalControlHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return LocalControlHTTPResponse(statusCode: statusCode, reasonPhrase: reasonPhrase, body: data)
    }

    /// Serializes a minimal HTTP/1.1 response with NO CORS headers (`Access-Control-*`).
    func serialized() -> Data {
        let header = [
            "HTTP/1.1 \(statusCode) \(reasonPhrase)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")
        var data = Data(header.utf8)
        data.append(body)
        return data
    }
}

@MainActor
@Observable
final class LocalControlServer {
    static let enabledKey = "tvbar.localControlEnabled"
    static let portKey = "tvbar.localControlPort"
    static let defaultPort: UInt16 = 47821
    static let portAttempts = 10
    nonisolated static let loopbackHost = "127.0.0.1"
    nonisolated static let maxBodyBytes = 65_536

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled {
                start()
            } else {
                stop()
            }
        }
    }

    var port: UInt16 {
        didSet {
            defaults.set(Int(port), forKey: Self.portKey)
            if isEnabled {
                start()
            }
        }
    }

    private(set) var isListening = false
    private(set) var activePort: UInt16?
    private(set) var lastError: String?

    @ObservationIgnored
    var onCommand: (@MainActor (LocalControlCommand) -> Bool)?

    @ObservationIgnored
    var healthProvider: (@MainActor () -> LocalControlHealth)?

    @ObservationIgnored
    private let defaults: UserDefaults

    @ObservationIgnored
    private var listener: NWListener?

    @ObservationIgnored
    private var closingListener: NWListener?

    @ObservationIgnored
    private var startsAfterClose = false

    @ObservationIgnored
    nonisolated private let queue = DispatchQueue(label: "tvbar.local-control")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        let savedPort = defaults.integer(forKey: Self.portKey)
        if (1024...65535).contains(savedPort) {
            self.port = UInt16(savedPort)
        } else {
            self.port = Self.defaultPort
        }
        if isEnabled {
            start()
        }
    }

    nonisolated static func isLoopbackHost(_ host: String) -> Bool {
        host.trimmingCharacters(in: .whitespacesAndNewlines) == loopbackHost
    }

    func start(host: String = loopbackHost) {
        stop()
        guard Self.isLoopbackHost(host) else {
            lastError = "Refused non-loopback bind address"
            isListening = false
            DiagnosticsLog.log("http", "Refused non-loopback bind address: \(host)")
            return
        }

        lastError = nil
        // A cancelled listener holds its port until it reports .cancelled.
        if closingListener != nil {
            startsAfterClose = true
            return
        }
        let last = min(Int(port) + Self.portAttempts - 1, Int(UInt16.max))
        listen(on: (Int(port)...last).map(UInt16.init))
    }

    private func listen(on candidates: [UInt16]) {
        guard let candidate = candidates.first, let nwPort = NWEndpoint.Port(rawValue: candidate) else {
            fail("Every port from \(port) to \(min(Int(port) + Self.portAttempts - 1, Int(UInt16.max))) is in use.")
            return
        }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)

        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                Task { @MainActor [weak self] in
                    guard let self, let newListener else { return }
                    self.handle(state, of: newListener, port: candidate, remaining: Array(candidates.dropFirst()))
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            listener = newListener
            newListener.start(queue: queue)
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func handle(_ state: NWListener.State, of source: NWListener, port candidate: UInt16, remaining: [UInt16]) {
        if source === closingListener {
            guard case .cancelled = state else { return }
            closingListener = nil
            if startsAfterClose {
                startsAfterClose = false
                start()
            }
            return
        }
        guard source === listener else { return }
        switch state {
        case .ready:
            isListening = true
            activePort = candidate
            DiagnosticsLog.log("http", "Local control listening on \(Self.loopbackHost):\(candidate)")
        case .failed(let error):
            source.cancel()
            listener = nil
            isListening = false
            activePort = nil
            if case .posix(.EADDRINUSE) = error {
                DiagnosticsLog.log("http", "Port \(candidate) is in use")
                listen(on: remaining)
            } else {
                fail(error.localizedDescription)
            }
        default:
            break
        }
    }

    private func fail(_ message: String) {
        lastError = message
        DiagnosticsLog.log("http", "Local control failed: \(message)")
    }

    func stop() {
        startsAfterClose = false
        if let listener {
            closingListener = listener
            listener.cancel()
        }
        listener = nil
        isListening = false
        activePort = nil
    }

    func handleHTTPRequest(rawData: Data) -> LocalControlHTTPResponse {
        guard let separatorRange = rawData.range(of: Data("\r\n\r\n".utf8)) else {
            return .json(400, "Bad Request", object: ["ok": false, "error": "Malformed HTTP request"])
        }

        let headerData = rawData[..<separatorRange.lowerBound]
        let bodyData = rawData[separatorRange.upperBound...]

        guard let headerText = String(data: headerData, encoding: .utf8) else {
            return .json(400, "Bad Request", object: ["ok": false, "error": "Invalid headers"])
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return .json(400, "Bad Request", object: ["ok": false, "error": "Missing request line"])
        }

        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            return .json(400, "Bad Request", object: ["ok": false, "error": "Invalid request line"])
        }

        let method = parts[0].uppercased()
        let path = String(parts[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        if let contentLengthStr = headers["content-length"],
           let contentLength = Int(contentLengthStr),
           contentLength > Self.maxBodyBytes {
            return .json(413, "Payload Too Large", object: ["ok": false, "error": "Body exceeds 64 KiB limit"])
        }

        if bodyData.count > Self.maxBodyBytes {
            return .json(413, "Payload Too Large", object: ["ok": false, "error": "Body exceeds 64 KiB limit"])
        }

        switch (method, path) {
        case ("GET", "/health"):
            let health = healthProvider?() ?? LocalControlHealth(ok: true, status: "unknown", connected: false)
            return .json(200, "OK", object: [
                "ok": health.ok,
                "status": health.status,
                "connected": health.connected,
            ])

        case ("POST", "/cmd"):
            let contentType = headers["content-type"]?.lowercased() ?? ""
            let mediaType = contentType.split(separator: ";").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard mediaType == "application/json" else {
                return .json(415, "Unsupported Media Type", object: [
                    "ok": false,
                    "error": "Content-Type must be application/json",
                ])
            }

            guard let command = LocalControlCommand.parseJSON(Data(bodyData)) else {
                return .json(400, "Bad Request", object: [
                    "ok": false,
                    "error": "Invalid command payload",
                ])
            }

            DiagnosticsLog.log("http", "POST /cmd -> \(command.logDescription)")
            let accepted = onCommand?(command) ?? false
            if accepted {
                return .json(200, "OK", object: ["ok": true])
            } else {
                return .json(409, "Conflict", object: ["ok": false, "error": "Command could not be executed"])
            }

        default:
            return .json(404, "Not Found", object: ["ok": false, "error": "Unknown route"])
        }
    }

    nonisolated private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: Data())
    }

    nonisolated private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] content, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let content {
                accumulated.append(content)
            }

            if accumulated.count > Self.maxBodyBytes + 8_192 {
                let response = LocalControlHTTPResponse.json(
                    413,
                    "Payload Too Large",
                    object: ["ok": false, "error": "Body exceeds 64 KiB limit"]
                )
                self.send(response, on: connection)
                return
            }

            if let headerEnd = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerSlice = accumulated[..<headerEnd.lowerBound]
                let expectedBodyLen = Self.parseContentLength(from: headerSlice)
                let receivedBodyLen = accumulated.count - headerEnd.upperBound
                if expectedBodyLen > Self.maxBodyBytes {
                    let response = LocalControlHTTPResponse.json(
                        413,
                        "Payload Too Large",
                        object: ["ok": false, "error": "Body exceeds 64 KiB limit"]
                    )
                    self.send(response, on: connection)
                    return
                }
                if receivedBodyLen >= expectedBodyLen || isComplete || error != nil {
                    let dataToHandle = accumulated
                    Task { @MainActor [weak self] in
                        guard let self else {
                            connection.cancel()
                            return
                        }
                        let response = self.handleHTTPRequest(rawData: dataToHandle)
                        self.send(response, on: connection)
                    }
                    return
                }
            }

            if isComplete || error != nil {
                let dataToHandle = accumulated
                Task { @MainActor [weak self] in
                    guard let self else {
                        connection.cancel()
                        return
                    }
                    let response = self.handleHTTPRequest(rawData: dataToHandle)
                    self.send(response, on: connection)
                }
                return
            }

            self.receiveRequest(on: connection, buffer: accumulated)
        }
    }

    nonisolated private static func parseContentLength(from headerData: Data.SubSequence) -> Int {
        guard let text = String(data: headerData, encoding: .utf8) else { return 0 }
        for line in text.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let value = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(value) ?? 0
            }
        }
        return 0
    }

    nonisolated private func send(_ response: LocalControlHTTPResponse, on connection: NWConnection) {
        connection.send(content: response.serialized(), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

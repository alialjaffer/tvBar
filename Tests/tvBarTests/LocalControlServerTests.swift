import Foundation
import Testing
@testable import tvBar

@MainActor
@Suite("LocalControlServer")
struct LocalControlServerTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "tvBarTests.LocalControl.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    @Test func parseTVBarURLRoutes() throws {
        #expect(
            LocalControlCommand.parse(url: try #require(URL(string: "tvbar://open?url=https://example.com/watch?v=abc")))
                == .openURL("https://example.com/watch?v=abc")
        )
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://open?url=not%20a%20url"))) == nil)
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://screen/off"))) == .screenOff)
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://screen/on"))) == .screenOn)
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://screen/invalid"))) == nil)
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://input/mac"))) == .switchToMacInput)
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://input/HDMI_2"))) == .switchInput("HDMI_2"))
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://volume/20"))) == .setVolume(20))
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://volume/101"))) == nil)
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://button/mute"))) == .button("MUTE"))
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://toast?msg=Hello%20TV"))) == .toast("Hello TV"))
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "tvbar://toast?msg=%20%20"))) == nil)
        #expect(LocalControlCommand.parse(url: try #require(URL(string: "http://screen/off"))) == nil)
    }

    @Test func logDescriptionRedactsURLSecrets() {
        let cmd = LocalControlCommand.openURL("https://example.com/play?token=secret123#t=9")
        #expect(cmd.logDescription == "openURL(https://example.com/play)")
        #expect(!cmd.logDescription.contains("secret123"))
    }

    @Test func refusesNonLoopbackBindAddresses() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(LocalControlServer.isLoopbackHost("127.0.0.1"))
        #expect(!LocalControlServer.isLoopbackHost("0.0.0.0"))
        #expect(!LocalControlServer.isLoopbackHost("192.168.1.10"))
        #expect(!LocalControlServer.isLoopbackHost("::"))

        let server = LocalControlServer(defaults: defaults)
        #expect(!server.isEnabled)
        server.start(host: "0.0.0.0")
        #expect(!server.isListening)
        #expect(server.lastError != nil)
    }

    @Test func healthEndpointAndNoCORSHeaders() throws {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let server = LocalControlServer(defaults: defaults)
        server.healthProvider = {
            LocalControlHealth(ok: true, status: "connected", connected: true)
        }

        let request = Data("GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8)
        let response = server.handleHTTPRequest(rawData: request)
        #expect(response.statusCode == 200)

        let wireText = try #require(String(data: response.serialized(), encoding: .utf8))
        #expect(!wireText.lowercased().contains("access-control-"))

        let json = try #require(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
        #expect(json["ok"] as? Bool == true)
        #expect(json["status"] as? String == "connected")
        #expect(json["connected"] as? Bool == true)
    }

    @Test func cmdEnforcesJSONContentTypeAndBodyCapAndDispatches() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var received: [LocalControlCommand] = []
        let server = LocalControlServer(defaults: defaults)
        server.onCommand = { cmd in
            received.append(cmd)
            return true
        }

        // Reject non-JSON Content-Type (CSRF guard)
        let plainReq = Data("POST /cmd HTTP/1.1\r\nContent-Type: text/plain\r\nContent-Length: 14\r\n\r\n{\"cmd\":\"mute\"}".utf8)
        let plainResp = server.handleHTTPRequest(rawData: plainReq)
        #expect(plainResp.statusCode == 415)
        #expect(received.isEmpty)

        // Reject > 64 KiB body
        let oversized = String(repeating: "a", count: LocalControlServer.maxBodyBytes + 1)
        let bigReq = Data("POST /cmd HTTP/1.1\r\nContent-Type: application/json\r\nContent-Length: \(oversized.utf8.count)\r\n\r\n\(oversized)".utf8)
        let bigResp = server.handleHTTPRequest(rawData: bigReq)
        #expect(bigResp.statusCode == 413)
        #expect(received.isEmpty)

        // Accept valid JSON command
        let body = "{\"cmd\":\"volume\",\"level\":25}"
        let validReq = Data("POST /cmd HTTP/1.1\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8)
        let validResp = server.handleHTTPRequest(rawData: validReq)
        #expect(validResp.statusCode == 200)
        #expect(received == [.setVolume(25)])
    }
}

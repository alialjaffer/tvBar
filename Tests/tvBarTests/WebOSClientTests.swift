import Testing
@testable import tvBar

@MainActor
@Suite("WebOSClient")
struct WebOSClientTests {
    @Test func extractYouTubeVideoID() {
        #expect(
            WebOSClient.extractYouTubeVideoID(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s")
                == "dQw4w9WgXcQ"
        )
        #expect(
            WebOSClient.extractYouTubeVideoID(from: "https://youtu.be/dQw4w9WgXcQ?si=abc")
                == "dQw4w9WgXcQ"
        )
        #expect(
            WebOSClient.extractYouTubeVideoID(from: "https://youtube.com/shorts/abc123XYZ?feature=share")
                == "abc123XYZ"
        )
        #expect(
            WebOSClient.extractYouTubeVideoID(from: "youtu.be/abc123")
                == "abc123"
        )
        #expect(WebOSClient.extractYouTubeVideoID(from: "https://example.com/watch?v=123") == nil)
        #expect(WebOSClient.extractYouTubeVideoID(from: "not a youtube link") == nil)
        #expect(WebOSClient.extractYouTubeVideoID(from: "   ") == nil)
    }

    @Test func isSSAPError() {
        #expect(WebOSClient.isSSAPError(["type": "error", "error": "401"]))
        #expect(WebOSClient.isSSAPError(["type": "response", "payload": ["returnValue": false]]))
        #expect(!WebOSClient.isSSAPError(["type": "response", "payload": ["returnValue": true]]))
        #expect(!WebOSClient.isSSAPError(["type": "registered", "payload": ["client-key": "abc"]]))
    }

    @Test func parseWebOSMajorVersion() {
        #expect(WebOSClient.parseWebOSMajorVersion(from: "webOSTV 24") == 24)
        #expect(WebOSClient.parseWebOSMajorVersion(from: "webOS 8.3.0") == 8)
        #expect(WebOSClient.parseWebOSMajorVersion(from: "OLED55C3 23") == 55)
        #expect(WebOSClient.parseWebOSMajorVersion(from: "unknown") == nil)
    }

    @Test func parsePowerState() {
        let active = WebOSClient.parsePowerState(from: [
            "type": "response",
            "payload": ["returnValue": true, "state": "Active"],
        ])
        #expect(active?.state == "Active")
        #expect(active?.isScreenOff == false)

        let screenOff = WebOSClient.parsePowerState(from: [
            "type": "response",
            "payload": ["returnValue": true, "state": "Screen Off"],
        ])
        #expect(screenOff?.state == "Screen Off")
        #expect(screenOff?.isScreenOff == true)

        let standby = WebOSClient.parsePowerState(from: [
            "type": "response",
            "payload": ["returnValue": true, "state": "Active Standby"],
        ])
        #expect(standby?.isScreenOff == true)

        #expect(WebOSClient.parsePowerState(from: ["type": "error", "error": "401"]) == nil)
    }

    @Test func sleepStateComesFromStateOrProcessing() {
        #expect(!WebOSClient.isAsleep(powerPayload: ["state": "Active"]))
        #expect(!WebOSClient.isAsleep(powerPayload: ["state": "Screen Off"]))
        #expect(WebOSClient.isAsleep(powerPayload: ["state": "Active Standby"]))
        #expect(WebOSClient.isAsleep(powerPayload: ["state": "Suspend"]))
        #expect(WebOSClient.isAsleep(powerPayload: ["state": "Active", "processing": "Request Power Off"]))
    }

    @Test @MainActor func readsBacklightWithoutPictureMode() {
        let client = WebOSClient()
        client.applyPictureSettings(from: ["type": "response", "payload": ["settings": ["backlight": "100"]]])
        #expect(client.backlight == 100)
        #expect(client.pictureMode == nil)
    }

    @Test func displaySettingsPayload() {
        let payload = WebOSClient.displaySettingsPayload(
            category: "picture",
            settings: ["backlight": 45, "pictureMode": "game"]
        )
        #expect(payload["category"] as? String == "picture")
        let settings = payload["settings"] as? [String: Any]
        #expect(settings?["backlight"] as? Int == 45)
        #expect(settings?["pictureMode"] as? String == "game")
    }

    @Test func parseRunningAppIDs() {
        let parsed = WebOSClient.parseRunningAppIDs(from: [
            "type": "response",
            "payload": [
                "returnValue": true,
                "running": [
                    ["id": "youtube.leanback.v4"],
                    ["id": "netflix"],
                    ["id": "  "],
                ],
            ],
        ])
        #expect(parsed == Set(["youtube.leanback.v4", "netflix"]))
        #expect(WebOSClient.parseRunningAppIDs(from: ["type": "response", "payload": [:]]) == nil)
    }
}

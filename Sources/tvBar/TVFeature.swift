import Foundation

enum TVFeature: String, Codable, CaseIterable, Sendable {
    case settings
    // v0.7.1 saved "privateListening" for TVs that only refused its malformed request.
    case privateListening = "privateListeningStream"
    case soundOutput
    case screenOff

    var title: String {
        switch self {
        case .settings: "Picture & Sound"
        case .privateListening: "Private Listening"
        case .soundOutput: "Sound Output"
        case .screenOff: "Screen Off"
        }
    }

    var refusalNotice: String {
        switch self {
        case .settings: "Your TV doesn't let apps change picture or sound settings."
        case .privateListening, .soundOutput, .screenOff: "Your TV doesn't support \(title)."
        }
    }
}

// MARK: - Availability Checks

extension TVFeature {
    typealias Reply = [String: Any]
    typealias Send = (_ uri: String, _ payload: [String: Any], _ completion: @escaping (Reply) -> Void) -> Void

    /// Asks the TV whether it offers this feature, without changing anything on it.
    /// The feature is unavailable only when the TV refuses every address it can live at.
    func check(clientKey: String, send: @escaping Send, report: @escaping (Bool) -> Void) {
        Self.check(uris[...], payload: checkPayload(clientKey: clientKey), send: send, report: report)
    }

    static func isRefusal(_ reply: Reply) -> Bool {
        let error = reply["error"] as? String ?? ""
        return error.hasPrefix("401") || error.hasPrefix("404")
    }

    private var uris: [String] {
        switch self {
        case .settings:
            ["ssap://settings/setSystemSettings", "ssap://com.webos.settingsservice/setSystemSettings"]
        case .privateListening:
            ["ssap://com.webos.service.soundshare/getStreamOutStatus"]
        case .soundOutput:
            ["ssap://audio/getSoundOutput"]
        case .screenOff:
            ["ssap://com.webos.service.tvpower/power/getPowerState", "ssap://com.webos.service.tv.power/getPowerState"]
        }
    }

    private func checkPayload(clientKey: String) -> [String: Any] {
        switch self {
        // TVs that let apps read settings can still refuse writes, so this writes an empty set.
        case .settings: ["category": "picture", "settings": [String: Any]()]
        case .privateListening: ["deviceParam": ["key": clientKey]]
        case .soundOutput, .screenOff: [:]
        }
    }

    private static func check(
        _ uris: ArraySlice<String>,
        payload: [String: Any],
        send: @escaping Send,
        report: @escaping (Bool) -> Void
    ) {
        guard let uri = uris.first else {
            report(false)
            return
        }
        send(uri, payload) { reply in
            if isRefusal(reply) {
                check(uris.dropFirst(), payload: payload, send: send, report: report)
            } else {
                report(true)
            }
        }
    }
}

import Foundation

enum TVFeature: String, Codable, Sendable {
    case settings
    // v0.7.1 saved "privateListening" for TVs that only refused its malformed request.
    case privateListening = "privateListeningStream"

    var refusalNotice: String {
        switch self {
        case .settings:
            "Your TV doesn't let apps change picture or sound settings, so tvBar hid those controls."
        case .privateListening:
            "Your TV doesn't support Private Listening, so tvBar hid it."
        }
    }
}

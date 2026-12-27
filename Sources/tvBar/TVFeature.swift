import Foundation

enum TVFeature: String, Codable, Sendable {
    case settings
    case privateListening

    var refusalNotice: String {
        switch self {
        case .settings:
            "Your TV doesn't let apps change picture or sound settings, so tvBar hid those controls."
        case .privateListening:
            "Your TV doesn't support Private Listening, so tvBar hid it."
        }
    }
}

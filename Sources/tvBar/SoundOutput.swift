enum SoundOutput: String, CaseIterable, Identifiable {
    case tvSpeaker = "tv_speaker"
    case tvAndExternalSpeaker = "tv_external_speaker"
    case arc = "external_arc"
    case optical = "external_optical"
    case bluetoothSoundbar = "bt_soundbar"
    case headphones = "headphone"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tvSpeaker: return "TV Speaker"
        case .tvAndExternalSpeaker: return "TV + External Speaker"
        case .arc: return "HDMI ARC"
        case .optical: return "Optical"
        case .bluetoothSoundbar: return "Bluetooth Soundbar"
        case .headphones: return "Headphones"
        }
    }

    var shortLabel: String {
        switch self {
        case .tvSpeaker: return "TV"
        case .tvAndExternalSpeaker: return "TV+Ext"
        case .arc: return "ARC"
        case .optical: return "Optical"
        case .bluetoothSoundbar: return "BT"
        case .headphones: return "HP"
        }
    }
}

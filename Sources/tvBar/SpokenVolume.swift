import Foundation

enum SpokenVolume: Equatable {
    case set(Int)
    case adjust(Int)
    case mute(Bool)

    static let defaultStep = 5

    private static let up: Set<String> = ["up", "louder", "increase", "raise", "higher"]
    private static let down: Set<String> = ["down", "quieter", "decrease", "lower", "reduce", "softer"]
    private static let fillers: Set<String> = [
        "volume", "the", "tv", "please", "turn", "make", "it", "set", "change", "put",
        "to", "at", "by", "percent", "point", "points", "pt", "pts", "sound",
    ]

    /// Returns nil unless every word belongs to a volume command, so ordinary dictation is left alone.
    static func parse(_ text: String) -> SpokenVolume? {
        let words = text.lowercased()
            .replacingOccurrences(of: "%", with: " percent ")
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        guard !words.isEmpty else { return nil }

        let muteWords = words.filter { !fillers.contains($0) }
        if muteWords == ["mute"] { return .mute(true) }
        if muteWords == ["unmute"] { return .mute(false) }

        var direction = 0
        var numberWords: [String] = []
        for word in words {
            if up.contains(word) {
                guard direction >= 0 else { return nil }
                direction = 1
            } else if down.contains(word) {
                guard direction <= 0 else { return nil }
                direction = -1
            } else if !fillers.contains(word) {
                numberWords.append(word)
            }
        }

        let names = Set(words)
        let isAboutVolume = names.contains("volume") || names.contains("sound")
            || names.contains("louder") || names.contains("quieter") || names.contains("softer")
            || (names.contains("turn") && names.contains("it") && direction != 0)
        guard isAboutVolume else { return nil }

        if numberWords.isEmpty {
            return direction == 0 ? nil : .adjust(direction * defaultStep)
        }
        guard let amount = number(from: numberWords) else { return nil }
        let targetsLevel = direction == 0 || (names.contains("to") && !names.contains("by"))
        return targetsLevel ? .set(min(amount, 100)) : .adjust(direction * min(amount, 100))
    }

    private static func number(from words: [String]) -> Int? {
        if words.count == 1, let value = Int(words[0]) { return value }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .spellOut
        return formatter.number(from: words.joined(separator: "-"))?.intValue
            ?? formatter.number(from: words.joined(separator: " "))?.intValue
    }
}

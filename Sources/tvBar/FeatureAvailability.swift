import Foundation
import Observation

@MainActor
@Observable
final class FeatureAvailability {
    private static let hidesUnavailableKey = "tvbar.hidesUnavailableFeatures"

    var hidesUnavailable: Bool {
        didSet { defaults.set(hidesUnavailable, forKey: Self.hidesUnavailableKey) }
    }
    private(set) var unavailable: Set<TVFeature> = []

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.hidesUnavailable = defaults.object(forKey: Self.hidesUnavailableKey) as? Bool ?? true
    }

    func shows(_ feature: TVFeature) -> Bool {
        !hidesUnavailable || !unavailable.contains(feature)
    }

    func restore(_ features: Set<TVFeature>) {
        unavailable = features
    }

    /// Returns whether this changed what is known about the TV.
    @discardableResult
    func set(_ feature: TVFeature, isAvailable: Bool) -> Bool {
        guard unavailable.contains(feature) == isAvailable else { return false }
        if isAvailable {
            unavailable.remove(feature)
        } else {
            unavailable.insert(feature)
        }
        return true
    }
}

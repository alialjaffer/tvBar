import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class PowerSync {
    static let storageKey = "tvbar.powerSync"

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.storageKey)
        }
    }

    @ObservationIgnored
    private let defaults: UserDefaults

    @ObservationIgnored
    private weak var client: WebOSClient?

    @ObservationIgnored
    private weak var savedTVs: SavedTVStore?

    @ObservationIgnored
    nonisolated(unsafe) private var sleepObserver: NSObjectProtocol?

    @ObservationIgnored
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?

    @ObservationIgnored
    nonisolated(unsafe) private var wakeReconnectTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.bool(forKey: Self.storageKey)
    }

    deinit {
        wakeReconnectTask?.cancel()
        let center = NSWorkspace.shared.notificationCenter
        if let sleepObserver {
            center.removeObserver(sleepObserver)
        }
        if let wakeObserver {
            center.removeObserver(wakeObserver)
        }
    }

    func attach(client: WebOSClient, savedTVs: SavedTVStore) {
        self.client = client
        self.savedTVs = savedTVs
        installObservers()
    }

    private func installObservers() {
        let center = NSWorkspace.shared.notificationCenter
        if let sleepObserver {
            center.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            center.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }

        sleepObserver = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWillSleep()
            }
        }

        wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDidWake()
            }
        }
    }

    private func handleWillSleep() {
        wakeReconnectTask?.cancel()
        wakeReconnectTask = nil
        guard isEnabled, let client else { return }
        client.powerOff()
    }

    private func handleDidWake() {
        guard isEnabled, let client, let savedTVs else { return }
        let activeIP = client.ip
        guard let mac = savedTVs.savedTVs.first(where: { $0.ip == activeIP })?.macAddress,
              !mac.isEmpty else {
            return
        }
        _ = WakeOnLAN.send(macAddress: mac)

        wakeReconnectTask?.cancel()
        wakeReconnectTask = Task { @MainActor [weak self, weak client] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.isEnabled, let client else { return }
            client.connect()
        }
    }
}

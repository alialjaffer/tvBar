import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class PowerSync {
    static let storageKey = "tvbar.powerSync"
    static let onlySleepOnMacInputKey = "tvbar.onlySleepOnMacInput"
    static let switchToMacOnWakeKey = "tvbar.switchToMacOnWake"

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.storageKey)
        }
    }

    var onlySleepOnMacInput: Bool {
        didSet {
            defaults.set(onlySleepOnMacInput, forKey: Self.onlySleepOnMacInputKey)
        }
    }

    var switchToMacOnWake: Bool {
        didSet {
            defaults.set(switchToMacOnWake, forKey: Self.switchToMacOnWakeKey)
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
    nonisolated(unsafe) private var screensWakeObserver: NSObjectProtocol?

    @ObservationIgnored
    nonisolated(unsafe) private var powerOffObserver: NSObjectProtocol?

    @ObservationIgnored
    private var isPoweringOff = false

    @ObservationIgnored
    nonisolated(unsafe) private var wakeReconnectTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.bool(forKey: Self.storageKey)
        if defaults.object(forKey: Self.onlySleepOnMacInputKey) == nil {
            self.onlySleepOnMacInput = true
        } else {
            self.onlySleepOnMacInput = defaults.bool(forKey: Self.onlySleepOnMacInputKey)
        }
        self.switchToMacOnWake = defaults.bool(forKey: Self.switchToMacOnWakeKey)
    }

    deinit {
        wakeReconnectTask?.cancel()
        let center = NSWorkspace.shared.notificationCenter
        if let sleepObserver {
            center.removeObserver(sleepObserver)
        }
        if let screensWakeObserver {
            center.removeObserver(screensWakeObserver)
        }
        if let powerOffObserver {
            center.removeObserver(powerOffObserver)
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
        if let screensWakeObserver {
            center.removeObserver(screensWakeObserver)
            self.screensWakeObserver = nil
        }
        if let powerOffObserver {
            center.removeObserver(powerOffObserver)
            self.powerOffObserver = nil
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

        // Observe display wake rather than didWakeNotification so background
        // Power Nap dark wakes do not turn the TV on unexpectedly.
        screensWakeObserver = center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreensDidWake()
            }
        }

        powerOffObserver = center.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWillPowerOff()
            }
        }
    }

    private func handleWillPowerOff() {
        isPoweringOff = true
        wakeReconnectTask?.cancel()
        wakeReconnectTask = nil
    }

    private func handleWillSleep() {
        wakeReconnectTask?.cancel()
        wakeReconnectTask = nil
        guard !isPoweringOff, isEnabled, let client else { return }

        if onlySleepOnMacInput,
           let savedTV = savedTVs?.savedTVs.first(where: { $0.ip == client.ip }),
           let macInputId = savedTV.macInputId,
           !macInputId.isEmpty {
            guard isForegroundOnMacInput(macInputId: macInputId, client: client) else {
                return
            }
        }

        client.powerOff()
    }

    private func isForegroundOnMacInput(macInputId: String, client: WebOSClient) -> Bool {
        guard let foreground = client.foregroundAppId, !foreground.isEmpty else {
            return false
        }
        if let targetAppId = client.inputs.first(where: { $0.id == macInputId })?.appId,
           !targetAppId.isEmpty,
           foreground == targetAppId {
            return true
        }
        let normalizedInputID = macInputId.replacingOccurrences(of: "_", with: "").lowercased()
        if !normalizedInputID.isEmpty, foreground.lowercased().contains(normalizedInputID) {
            return true
        }
        return false
    }

    private func handleScreensDidWake() {
        guard !isPoweringOff, isEnabled, let client, let savedTVs else { return }
        let activeIP = client.ip
        let savedTV = savedTVs.savedTVs.first(where: { $0.ip == activeIP })
        let mac = savedTV?.macAddress.flatMap { $0.isEmpty ? nil : $0 }
        let macInputId = savedTV?.macInputId.flatMap { $0.isEmpty ? nil : $0 }

        if let mac {
            _ = WakeOnLAN.send(macAddress: mac, ip: activeIP)
        }

        let shouldSwitch = switchToMacOnWake && macInputId != nil
        guard mac != nil || shouldSwitch else { return }

        wakeReconnectTask?.cancel()
        wakeReconnectTask = Task { @MainActor [weak self, weak client] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.isEnabled, let client else { return }
            if mac != nil || client.status != .connected {
                client.connect()
            }
            guard shouldSwitch, let macInputId else { return }

            for _ in 0..<20 {
                if client.status == .connected {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled, self.isEnabled, client.status == .connected else { return }
                    client.switchInput(macInputId)
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, self.isEnabled else { return }
            }
        }
    }
}

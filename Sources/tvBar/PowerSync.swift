import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class PowerSync {
    static let storageKey = "tvbar.powerSync"
    static let onlySleepOnMacInputKey = "tvbar.onlySleepOnMacInput"
    static let switchToMacOnWakeKey = "tvbar.switchToMacOnWake"
    static let displaySleepOLEDKey = "tvbar.displaySleepOLED"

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

    var displaySleepOLED: Bool {
        didSet {
            defaults.set(displaySleepOLED, forKey: Self.displaySleepOLEDKey)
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
    nonisolated(unsafe) private var screenSleepObserver: NSObjectProtocol?

    @ObservationIgnored
    nonisolated(unsafe) private var screenWakeObserver: NSObjectProtocol?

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
        self.displaySleepOLED = defaults.bool(forKey: Self.displaySleepOLEDKey)
    }

    deinit {
        wakeReconnectTask?.cancel()
        let center = NSWorkspace.shared.notificationCenter
        for observer in [sleepObserver, screenSleepObserver, screenWakeObserver, powerOffObserver] {
            if let observer {
                center.removeObserver(observer)
            }
        }
    }

    func attach(client: WebOSClient, savedTVs: SavedTVStore) {
        self.client = client
        self.savedTVs = savedTVs
        installObservers()
    }

    nonisolated static func shouldAllowSleepAction(
        onlySleepOnMacInput: Bool,
        macInputId: String?,
        foregroundAppId: String?,
        inputs: [TVInput]
    ) -> Bool {
        guard onlySleepOnMacInput,
              let macInputId,
              !macInputId.isEmpty else {
            return true
        }
        return isForegroundOnMacInput(
            macInputId: macInputId,
            foregroundAppId: foregroundAppId,
            inputs: inputs
        )
    }

    nonisolated static func isForegroundOnMacInput(
        macInputId: String,
        foregroundAppId: String?,
        inputs: [TVInput]
    ) -> Bool {
        guard let foreground = foregroundAppId, !foreground.isEmpty else {
            return false
        }
        if let targetAppId = inputs.first(where: { $0.id == macInputId })?.appId,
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

    private func installObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for observer in [sleepObserver, screenSleepObserver, screenWakeObserver, powerOffObserver] {
            if let observer {
                center.removeObserver(observer)
            }
        }
        sleepObserver = nil
        powerOffObserver = nil
        screenSleepObserver = nil
        screenWakeObserver = nil

        sleepObserver = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWillSleep()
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

        screenSleepObserver = center.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreensDidSleep()
            }
        }

        screenWakeObserver = center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreensDidWake()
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

        let savedTV = savedTVs?.savedTVs.first(where: { $0.ip == client.ip })
        guard Self.shouldAllowSleepAction(
            onlySleepOnMacInput: onlySleepOnMacInput,
            macInputId: savedTV?.macInputId,
            foregroundAppId: client.foregroundAppId,
            inputs: client.inputs
        ) else {
            DiagnosticsLog.log("power", "Skipping TV sleep: not on Mac input")
            return
        }

        DiagnosticsLog.log("power", "Mac sleeping: powering off TV \(client.ip)")
        client.powerOff()
    }

    private func handleScreensDidSleep() {
        guard displaySleepOLED, let client, client.status == .connected else { return }
        let savedTV = savedTVs?.savedTVs.first(where: { $0.ip == client.ip })
        guard Self.shouldAllowSleepAction(
            onlySleepOnMacInput: onlySleepOnMacInput,
            macInputId: savedTV?.macInputId,
            foregroundAppId: client.foregroundAppId,
            inputs: client.inputs
        ) else {
            DiagnosticsLog.log("power", "Skipping OLED screen off: not on Mac input")
            return
        }

        DiagnosticsLog.log("power", "Display slept: turning off OLED screen")
        client.turnOffScreen()
    }

    /// Single wake coordinator with short retry backoff for both PowerSync-enabled
    /// and standard wake reconnects. It listens for display wake rather than
    /// didWakeNotification so background Power Nap dark wakes never turn the TV on.
    private func handleScreensDidWake() {
        guard !isPoweringOff, let client else { return }
        let activeIP = client.ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !activeIP.isEmpty else { return }

        let savedTV = savedTVs?.savedTVs.first(where: { $0.ip == activeIP })
        let mac = isEnabled ? savedTV?.macAddress.flatMap { $0.isEmpty ? nil : $0 } : nil
        let macInputId = savedTV?.macInputId.flatMap { $0.isEmpty ? nil : $0 }
        let shouldSwitch = isEnabled && switchToMacOnWake && macInputId != nil

        if let mac {
            DiagnosticsLog.log("power", "Display woke: sending Wake-on-LAN to \(activeIP)")
            _ = WakeOnLAN.send(macAddress: mac, ip: activeIP)
        } else {
            DiagnosticsLog.log("power", "Display woke: scheduling reconnect for \(activeIP)")
        }

        wakeReconnectTask?.cancel()
        let initialDelay: Duration = mac != nil ? .seconds(2) : .milliseconds(750)
        let retryDelays: [Duration] = [initialDelay, .seconds(2), .seconds(4)]

        wakeReconnectTask = Task { @MainActor [weak self, weak client] in
            for (attempt, delay) in retryDelays.enumerated() {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let client else { return }
                if client.status == .connected {
                    break
                }
                DiagnosticsLog.log("power", "Wake reconnect attempt \(attempt + 1) to \(client.ip)")
                client.connect()
                if attempt == retryDelays.count - 1 {
                    break
                }
            }

            guard let self, let client else { return }
            if self.displaySleepOLED && client.status == .connected && client.isScreenOff {
                client.turnOnScreen()
            }

            guard shouldSwitch, let macInputId else { return }
            for _ in 0..<20 {
                if client.status == .connected {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled, self.isEnabled, client.status == .connected else { return }
                    DiagnosticsLog.log("power", "Switching TV to Mac input \(macInputId)")
                    client.switchInput(macInputId)
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, self.isEnabled else { return }
            }
        }
    }
}

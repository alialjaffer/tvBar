import AppKit

@MainActor
final class StatusBarQuickMenu: NSObject {
    private weak var client: WebOSClient?
    private weak var savedTVs: SavedTVStore?
    private weak var sleepTimer: SleepTimer?

    init(client: WebOSClient, savedTVs: SavedTVStore, sleepTimer: SleepTimer) {
        self.client = client
        self.savedTVs = savedTVs
        self.sleepTimer = sleepTimer
        super.init()
    }

    func show(for button: NSStatusBarButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let isConnected = client?.status == .connected && client?.isAsleep != true

        let muteTitle = (client?.isMuted == true) ? "Unmute" : "Mute"
        let muteItem = NSMenuItem(title: muteTitle, action: #selector(toggleMute), keyEquivalent: "")
        muteItem.target = self
        muteItem.isEnabled = isConnected
        menu.addItem(muteItem)

        if client?.features.shows(.screenOff) != false {
            let screenTitle = (client?.isScreenOff == true) ? "Screen On" : "Screen Off"
            let screenItem = NSMenuItem(title: screenTitle, action: #selector(toggleScreen), keyEquivalent: "")
            screenItem.target = self
            screenItem.isEnabled = isConnected
            menu.addItem(screenItem)
        }

        if let sleepTimer, sleepTimer.isActive {
            let cancelTimerItem = NSMenuItem(
                title: "Cancel Sleep Timer (\(sleepTimer.formattedRemaining))",
                action: #selector(cancelSleepTimer),
                keyEquivalent: ""
            )
            cancelTimerItem.target = self
            menu.addItem(cancelTimerItem)
        } else {
            let timerItem = NSMenuItem(title: "Sleep Timer 30m", action: #selector(startSleepTimer30m), keyEquivalent: "")
            timerItem.target = self
            timerItem.isEnabled = isConnected
            menu.addItem(timerItem)
        }

        menu.addItem(.separator())

        if !isConnected, currentMAC != nil {
            let wakeItem = NSMenuItem(title: "Wake TV", action: #selector(wakeTV), keyEquivalent: "")
            wakeItem.target = self
            menu.addItem(wakeItem)
        } else {
            let powerItem = NSMenuItem(title: "Power Off", action: #selector(powerOffTV), keyEquivalent: "")
            powerItem.target = self
            powerItem.isEnabled = isConnected && (client?.isTurningOff != true)
            menu.addItem(powerItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit tvBar", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)
    }

    @objc private func toggleMute() {
        client?.button("MUTE")
    }

    @objc private func toggleScreen() {
        client?.toggleScreen()
    }

    @objc private func startSleepTimer30m() {
        guard let client else { return }
        sleepTimer?.start(minutes: 30, client: client)
    }

    @objc private func cancelSleepTimer() {
        sleepTimer?.cancel()
    }

    private var currentMAC: String? {
        guard let client else { return nil }
        return savedTVs?.savedTV(forIP: client.ip)?.macAddress
    }

    @objc private func wakeTV() {
        guard let currentMAC else { return }
        client?.wake(macAddress: currentMAC)
    }

    @objc private func powerOffTV() {
        client?.powerOff()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

import AppKit

@MainActor
final class StatusBarQuickMenu: NSObject {
    private weak var client: WebOSClient?
    private weak var sleepTimer: SleepTimer?
    private var eventMonitor: Any?

    init(client: WebOSClient, sleepTimer: SleepTimer) {
        self.client = client
        self.sleepTimer = sleepTimer
        super.init()
        installMonitor()
    }

    private func installMonitor() {
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self,
                  let contentView = event.window?.contentView,
                  let button = Self.findStatusBarButton(in: contentView) else {
                return event
            }
            self.showMenu(for: button, event: event)
            return nil
        }
    }

    private func showMenu(for button: NSStatusBarButton, event: NSEvent) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let isConnected = client?.status == .connected

        let muteTitle = (client?.isMuted == true) ? "Unmute" : "Mute"
        let muteItem = NSMenuItem(title: muteTitle, action: #selector(toggleMute), keyEquivalent: "")
        muteItem.target = self
        muteItem.isEnabled = isConnected
        menu.addItem(muteItem)

        let screenTitle = (client?.isScreenOff == true) ? "Screen On" : "Screen Off"
        let screenItem = NSMenuItem(title: screenTitle, action: #selector(toggleScreen), keyEquivalent: "")
        screenItem.target = self
        screenItem.isEnabled = isConnected
        menu.addItem(screenItem)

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

        let powerItem = NSMenuItem(title: "Power Off", action: #selector(powerOffTV), keyEquivalent: "")
        powerItem.target = self
        powerItem.isEnabled = isConnected && (client?.isTurningOff != true)
        menu.addItem(powerItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit tvBar", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        NSMenu.popUpContextMenu(menu, with: event, for: button)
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

    @objc private func powerOffTV() {
        client?.powerOff()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private static func findStatusBarButton(in view: NSView) -> NSStatusBarButton? {
        if let button = view as? NSStatusBarButton {
            return button
        }
        for subview in view.subviews {
            if let button = findStatusBarButton(in: subview) {
                return button
            }
        }
        return nil
    }
}

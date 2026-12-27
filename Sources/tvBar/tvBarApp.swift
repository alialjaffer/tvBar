import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onOpenURL: ((URL) -> Void)?

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            onOpenURL?(url)
        }
    }
}

@main
struct tvBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let client: WebOSClient
    private let ui: PanelState
    private let updates: UpdateModel
    private let savedTVs: SavedTVStore
    private let discovery: TVDiscovery
    private let voice: VoiceController
    private let powerSync: PowerSync
    private let appIcons: AppIconCache
    private let favorites: FavoriteAppsStore
    private let sleepTimer: SleepTimer
    private let privateListening: PrivateListening
    private let sceneStore: SceneStore
    private let quickMenu: StatusBarQuickMenu
    private let hotkey: GlobalHotkey
    private let localControl: LocalControlServer

    init() {
        if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            let myPID = ProcessInfo.processInfo.processIdentifier
            if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first(where: { $0.processIdentifier != myPID }) {
                existing.activate()
                exit(0)
            }
        }
        let client = WebOSClient()
        let ui = PanelState()
        let updates = UpdateModel()
        let savedTVs = SavedTVStore()
        let discovery = TVDiscovery()
        let voice = VoiceController()
        let powerSync = PowerSync()
        let appIcons = AppIconCache()
        let favorites = FavoriteAppsStore()
        let sleepTimer = SleepTimer()
        let privateListening = PrivateListening()
        let sceneStore = SceneStore()
        let quickMenu = StatusBarQuickMenu(client: client, sleepTimer: sleepTimer)
        powerSync.attach(client: client, savedTVs: savedTVs)
        discovery.attach(savedTVs: savedTVs, client: client)
        let hotkey = GlobalHotkey { action in
            switch action {
            case .togglePopover:
                GlobalHotkey.toggleMenuBarExtra()
            case .toggleScreenOff:
                client.toggleScreen()
            case .mute:
                client.button("MUTE")
            case .switchToMacInput:
                if let macInputId = savedTVs.savedTV(forIP: client.ip)?.macInputId, !macInputId.isEmpty {
                    client.switchInput(macInputId)
                }
            case .startPointerCapture:
                GlobalHotkey.toggleMenuBarExtra()
                ui.isCaptured = true
            }
        }
        let localControl = LocalControlServer()
        let executeCommand: @MainActor (LocalControlCommand) -> Bool = { command in
            switch command {
            case .openURL(let url):
                return client.openURL(url)
            case .screenOff:
                client.turnOffScreen()
                return true
            case .screenOn:
                client.turnOnScreen()
                return true
            case .switchToMacInput:
                guard let macInputId = savedTVs.savedTV(forIP: client.ip)?.macInputId,
                      !macInputId.isEmpty else {
                    return false
                }
                client.switchInput(macInputId)
                return true
            case .switchInput(let id):
                client.switchInput(id)
                return true
            case .setVolume(let level):
                client.setVolume(level)
                return true
            case .button(let name):
                client.button(name)
                return true
            case .toast(let msg):
                client.createToast(msg)
                return true
            }
        }
        localControl.onCommand = executeCommand
        localControl.healthProvider = {
            LocalControlHealth(
                ok: true,
                status: client.status.rawValue,
                connected: client.status == .connected
            )
        }
        ui.ipDraft = client.ip
        ui.macDraft = savedTVs.savedTV(forIP: client.ip)?.macAddress ?? ""
        self.client = client
        self.ui = ui
        self.updates = updates
        self.savedTVs = savedTVs
        self.discovery = discovery
        self.voice = voice
        self.powerSync = powerSync
        self.appIcons = appIcons
        self.favorites = favorites
        self.sleepTimer = sleepTimer
        self.privateListening = privateListening
        self.sceneStore = sceneStore
        self.quickMenu = quickMenu
        self.hotkey = hotkey
        self.localControl = localControl
        appDelegate.onOpenURL = { url in
            guard let cmd = LocalControlCommand.parse(url: url) else {
                DiagnosticsLog.log("control", "Ignored invalid tvbar:// URL: \(DiagnosticsLog.redactURL(url))")
                return
            }
            DiagnosticsLog.log("control", "Executing URL command: \(cmd.logDescription)")
            _ = executeCommand(cmd)
        }
        client.connect()
        discovery.scan()
        updates.start()
        if localControl.isEnabled {
            localControl.start()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(
                client: client,
                ui: ui,
                updates: updates,
                savedTVs: savedTVs,
                discovery: discovery,
                voice: voice,
                powerSync: powerSync,
                appIcons: appIcons,
                favorites: favorites,
                sleepTimer: sleepTimer,
                privateListening: privateListening,
                sceneStore: sceneStore,
                hotkey: hotkey,
                localControl: localControl
            )
        } label: {
            Image(nsImage: MenuBarIcon.remote(connected: client.status == .connected))
        }
        .menuBarExtraStyle(.window)
    }
}

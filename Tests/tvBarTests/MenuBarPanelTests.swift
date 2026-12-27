import AppKit
import SwiftUI
import Testing
import TVBarStorage
@testable import tvBar

@Suite("MenuBarPanel", .serialized)
@MainActor
struct MenuBarPanelTests {
    @Test func realPanelOpensGrowsAndCloses() async throws {
        _ = NSApplication.shared
        let suiteName = "tvBarTests.MenuBarPanel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let client = WebOSClient()
        client.ip = ""
        let ui = PanelState()
        let savedTVs = SavedTVStore(defaults: defaults)
        savedTVs.upsert(name: "Living Room", ip: "192.0.2.10")
        let updates = UpdateModel()
        let discovery = TVDiscovery()
        let voice = VoiceController()
        let powerSync = PowerSync()
        let appIcons = AppIconCache()
        let favorites = FavoriteAppsStore()
        let sleepTimer = SleepTimer()
        let privateListening = PrivateListening()
        let hotkey = GlobalHotkey(defaults: defaults, registerImmediately: false)
        let localControl = LocalControlServer()
        let menuBar = MenuBarPanelController(content: {
            AnyView(PanelView(
                client: client, ui: ui, updates: updates, savedTVs: savedTVs, discovery: discovery,
                voice: voice, powerSync: powerSync, appIcons: appIcons, favorites: favorites,
                sleepTimer: sleepTimer, privateListening: privateListening,
                hotkey: hotkey, localControl: localControl
            ))
        }, banner: { AnyView(NoticeBanner(client: client)) }, onSecondaryClick: { _ in })

        for _ in 0..<2 {
            menuBar.open()
            try await Task.sleep(for: .milliseconds(500))
            let closed = try #require(menuBar.panelFrame)
            ui.showMoreKeys = true
            ui.showPictureAndSound = true
            ui.showSettings = true
            try await Task.sleep(for: .milliseconds(700))
            let grown = try #require(menuBar.panelFrame)
            #expect(grown.height > closed.height + 100)
            #expect(abs(grown.maxY - closed.maxY) < 1)
            ui.showCommandPalette = true
            try await Task.sleep(for: .milliseconds(300))
            ui.showCommandPalette = false
            ui.showMoreKeys = false
            ui.showPictureAndSound = false
            ui.showSettings = false
            try await Task.sleep(for: .milliseconds(700))
            let shrunk = try #require(menuBar.panelFrame)
            #expect(abs(shrunk.height - closed.height) < 1)
            menuBar.close()
            #expect(!menuBar.isOpen)
        }
    }
}

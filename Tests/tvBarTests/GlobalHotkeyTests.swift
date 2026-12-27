import Carbon.HIToolbox
import Foundation
import Testing
@testable import tvBar

@MainActor
@Suite("GlobalHotkey")
struct GlobalHotkeyTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "tvBarTests.GlobalHotkey.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    @Test func defaultBindingPreservesCmdShiftT() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hotkey = GlobalHotkey(defaults: defaults, registerImmediately: false)
        let toggle = hotkey.binding(for: .togglePopover)
        #expect(toggle?.keyCode == UInt32(kVK_ANSI_T))
        #expect(toggle?.modifiers == UInt32(cmdKey | shiftKey))
        #expect(toggle?.displayString == "⇧⌘T")
        #expect(hotkey.binding(for: .mute) == nil)
    }

    @Test func setClearDeduplicatePersistAndResetBindings() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hotkey = GlobalHotkey(defaults: defaults, registerImmediately: false)
        let muteShortcut = KeyShortcut(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(controlKey | optionKey))
        hotkey.setBinding(muteShortcut, for: .mute)
        #expect(hotkey.binding(for: .mute)?.displayString == "⌃⌥M")

        // Assigning the same shortcut to another action removes the duplicate.
        hotkey.setBinding(muteShortcut, for: .toggleScreenOff)
        #expect(hotkey.binding(for: .toggleScreenOff) == muteShortcut)
        #expect(hotkey.binding(for: .mute) == nil)

        // Reloading from UserDefaults preserves bindings.
        let reloaded = GlobalHotkey(defaults: defaults, registerImmediately: false)
        #expect(reloaded.binding(for: .toggleScreenOff) == muteShortcut)

        reloaded.setBinding(nil, for: .togglePopover)
        #expect(reloaded.binding(for: .togglePopover) == nil)

        reloaded.resetAllBindings()
        #expect(reloaded.binding(for: .togglePopover)?.displayString == "⇧⌘T")
        #expect(reloaded.binding(for: .toggleScreenOff) == nil)
    }
}

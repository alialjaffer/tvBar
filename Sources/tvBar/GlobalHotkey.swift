import AppKit
import Carbon.HIToolbox
import Foundation
import Observation

struct KeyShortcut: Codable, Equatable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32

    var displayString: String {
        var result = ""
        if (modifiers & UInt32(controlKey)) != 0 { result.append("⌃") }
        if (modifiers & UInt32(optionKey)) != 0 { result.append("⌥") }
        if (modifiers & UInt32(shiftKey)) != 0 { result.append("⇧") }
        if (modifiers & UInt32(cmdKey)) != 0 { result.append("⌘") }
        result.append(Self.keyName(for: keyCode))
        return result
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Escape: return "⎋"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Grave: return "`"
        default: return "Key\(keyCode)"
        }
    }
}

enum HotkeyAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case togglePopover
    case toggleScreenOff
    case mute
    case switchToMacInput
    case startPointerCapture

    var id: String { rawValue }

    var hotKeyID: UInt32 {
        switch self {
        case .togglePopover: return 1
        case .toggleScreenOff: return 2
        case .mute: return 3
        case .switchToMacInput: return 4
        case .startPointerCapture: return 5
        }
    }

    var title: String {
        switch self {
        case .togglePopover: return "Toggle tvBar"
        case .toggleScreenOff: return "Toggle OLED screen"
        case .mute: return "Mute / unmute"
        case .switchToMacInput: return "Switch to Mac input"
        case .startPointerCapture: return "Start pointer capture"
        }
    }

    var defaultShortcut: KeyShortcut? {
        switch self {
        case .togglePopover:
            return KeyShortcut(
                keyCode: UInt32(kVK_ANSI_T),
                modifiers: UInt32(cmdKey | shiftKey)
            )
        default:
            return nil
        }
    }

    static func action(forHotKeyID id: UInt32) -> HotkeyAction? {
        allCases.first { $0.hotKeyID == id }
    }
}

@MainActor
@Observable
final class GlobalHotkey {
    static let storageKey = "tvbar.hotkeys"
    private static let signature: OSType = 0x5456_4252 // "TVBR"

    private(set) var bindings: [HotkeyAction: KeyShortcut] = [:]

    @ObservationIgnored
    private let defaults: UserDefaults

    @ObservationIgnored
    private var handlers: [HotkeyAction: @MainActor () -> Void] = [:]

    @ObservationIgnored
    nonisolated(unsafe) private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]

    @ObservationIgnored
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?

    var isRegistered: Bool {
        !hotKeyRefs.isEmpty
    }

    init(
        defaults: UserDefaults = .standard,
        registerImmediately: Bool = true,
        onAction: @MainActor @escaping (HotkeyAction) -> Void = { _ in }
    ) {
        self.defaults = defaults
        self.handlers[.togglePopover] = { onAction(.togglePopover) }
        for action in HotkeyAction.allCases {
            self.handlers[action] = { onAction(action) }
        }
        self.bindings = Self.loadBindings(from: defaults)
        if registerImmediately {
            reregisterAll()
        }
    }

    convenience init(onTrigger: @MainActor @escaping () -> Void) {
        self.init(defaults: .standard, registerImmediately: true) { action in
            if action == .togglePopover {
                onTrigger()
            }
        }
    }

    deinit {
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    func binding(for action: HotkeyAction) -> KeyShortcut? {
        bindings[action]
    }

    func setActionHandler(_ action: HotkeyAction, handler: @MainActor @escaping () -> Void) {
        handlers[action] = handler
    }

    func setBinding(_ shortcut: KeyShortcut?, for action: HotkeyAction) {
        if let shortcut {
            // Avoid duplicate bindings for the same shortcut.
            for (otherAction, otherShortcut) in bindings where otherAction != action && otherShortcut == shortcut {
                bindings.removeValue(forKey: otherAction)
            }
            bindings[action] = shortcut
        } else {
            bindings.removeValue(forKey: action)
        }
        saveBindings()
        reregisterAll()
    }

    func resetBinding(for action: HotkeyAction) {
        setBinding(action.defaultShortcut, for: action)
    }

    func resetAllBindings() {
        bindings = Self.defaultBindings()
        saveBindings()
        reregisterAll()
    }

    func unregister() {
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    func reregisterAll() {
        unregister()
        guard !bindings.isEmpty else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        var handlerRef: EventHandlerRef?
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetEventDispatcherTarget(),
            Self.eventHandler,
            1,
            &eventSpec,
            userData,
            &handlerRef
        )
        guard installStatus == noErr else { return }
        eventHandlerRef = handlerRef

        for (action, shortcut) in bindings {
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.hotKeyID)
            var ref: EventHotKeyRef?
            let registerStatus = RegisterEventHotKey(
                shortcut.keyCode,
                shortcut.modifiers,
                hotKeyID,
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            if registerStatus == noErr, let ref {
                hotKeyRefs[action.hotKeyID] = ref
            }
        }
    }

    static func defaultBindings() -> [HotkeyAction: KeyShortcut] {
        var result: [HotkeyAction: KeyShortcut] = [:]
        for action in HotkeyAction.allCases {
            if let shortcut = action.defaultShortcut {
                result[action] = shortcut
            }
        }
        return result
    }

    private static func loadBindings(from defaults: UserDefaults) -> [HotkeyAction: KeyShortcut] {
        guard let data = defaults.data(forKey: storageKey),
              let raw = try? JSONDecoder().decode([String: KeyShortcut].self, from: data) else {
            return defaultBindings()
        }
        var loaded: [HotkeyAction: KeyShortcut] = [:]
        for (key, value) in raw {
            if let action = HotkeyAction(rawValue: key) {
                loaded[action] = value
            }
        }
        return loaded
    }

    private func saveBindings() {
        var raw: [String: KeyShortcut] = [:]
        for (action, shortcut) in bindings {
            raw[action.rawValue] = shortcut
        }
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    static func toggleMenuBarExtra() {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows {
            guard let contentView = window.contentView,
                  let button = findStatusBarButton(in: contentView) else {
                continue
            }
            button.performClick(nil)
            return
        }
    }

    private static let eventHandler: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else {
            return OSStatus(eventNotHandledErr)
        }

        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr else {
            return status
        }

        let capturedID = hotKeyID
        let rawAddress = UInt(bitPattern: userData)
        return MainActor.assumeIsolated {
            guard capturedID.signature == GlobalHotkey.signature,
                  let action = HotkeyAction.action(forHotKeyID: capturedID.id),
                  let pointer = UnsafeMutableRawPointer(bitPattern: rawAddress) else {
                return OSStatus(eventNotHandledErr)
            }
            let instance = Unmanaged<GlobalHotkey>.fromOpaque(pointer).takeUnretainedValue()
            instance.handlers[action]?()
            return OSStatus(noErr)
        }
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

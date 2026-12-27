import AppKit
import Carbon.HIToolbox

@MainActor
final class GlobalHotkey {
    private static let signature: OSType = 0x5456_4252 // "TVBR"
    private static let keyCode: UInt32 = UInt32(kVK_ANSI_T)
    private static let modifiers: UInt32 = UInt32(cmdKey | shiftKey)
    private static let identifier: UInt32 = 1

    private let onTrigger: @MainActor () -> Void
    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?

    var isRegistered: Bool {
        hotKeyRef != nil
    }

    init(onTrigger: @MainActor @escaping () -> Void) {
        self.onTrigger = onTrigger
        register()
    }

    deinit {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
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

    private func register() {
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

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.identifier)
        var ref: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            Self.keyCode,
            Self.modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &ref
        )
        guard registerStatus == noErr else {
            if let handler = eventHandlerRef {
                RemoveEventHandler(handler)
                eventHandlerRef = nil
            }
            return
        }
        hotKeyRef = ref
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
                  capturedID.id == GlobalHotkey.identifier,
                  let pointer = UnsafeMutableRawPointer(bitPattern: rawAddress) else {
                return OSStatus(eventNotHandledErr)
            }
            let instance = Unmanaged<GlobalHotkey>.fromOpaque(pointer).takeUnretainedValue()
            instance.onTrigger()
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

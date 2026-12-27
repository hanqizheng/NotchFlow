import AppKit
import Carbon
import Foundation
import NotchFlowCore

@MainActor
final class GlobalHotKeyManager {
    enum Action: UInt32, CaseIterable {
        case toggleIsland = 1
        case toggleExpand = 2
        case jumpToTerminal = 3
        case switchWindowPrev = 4
        case switchWindowNext = 5
        case switchTabPrev = 6
        case switchTabNext = 7
        case nextPending = 8
        case returnToWork = 9
    }

    var onRegistrationResult: ((Action, String?) -> Void)?
    private var hotKeyRefs: [Action: EventHotKeyRef] = [:]
    private var handlers: [Action: () -> Void] = [:]
    private var eventHandlerRef: EventHandlerRef?

    private static let signature: OSType = 0x4E464C57 // 'NFLW'

    func register(action: Action, binding: ShortcutBinding, onTrigger: @escaping () -> Void) {
        unregister(action: action)
        guard binding.isEnabled else {
            onRegistrationResult?(action, nil)
            return
        }
        let ref = registerSystemHotKey(action: action, binding: binding)
        handleRegistration(action: action, binding: binding, ref: ref, onTrigger: onTrigger)
    }

    private func registerSystemHotKey(action: Action, binding: ShortcutBinding) -> EventHotKeyRef? {
        guard ensureEventHandlerInstalled() == noErr else { return nil }
        let hkID = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            binding.keyCode, binding.carbonModifiers, hkID, GetApplicationEventTarget(), 0, &ref
        )
        return status == noErr ? ref : nil
    }

    func handleRegistration(
        action: Action, binding: ShortcutBinding, ref: EventHotKeyRef?, onTrigger: @escaping () -> Void
    ) {
        guard let ref else {
            onRegistrationResult?(action, binding.displayLabel)
            return
        }
        hotKeyRefs[action] = ref
        handlers[action] = onTrigger
        onRegistrationResult?(action, nil)
    }

    func unregister(action: Action) {
        if let ref = hotKeyRefs.removeValue(forKey: action) {
            UnregisterEventHotKey(ref)
        }
        handlers.removeValue(forKey: action)
    }

    func unregisterAll() {
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        handlers.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func ensureEventHandlerInstalled() -> OSStatus {
        guard eventHandlerRef == nil else { return noErr }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        return InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                var hkID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard err == noErr,
                      hkID.signature == GlobalHotKeyManager.signature,
                      let action = Action(rawValue: hkID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    manager.handlers[action]?()
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    static func binding(from event: NSEvent) -> ShortcutBinding? {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        // Require at least one non-shift modifier so normal typing is never hijacked
        guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control) else {
            return nil
        }

        let keyCode = UInt32(event.keyCode)
        guard let keyLabel = keyName(for: keyCode) else { return nil }

        var carbonMods: UInt32 = 0
        var label = ""
        if flags.contains(.control) {
            carbonMods |= UInt32(controlKey)
            label += "⌃"
        }
        if flags.contains(.option) {
            carbonMods |= UInt32(optionKey)
            label += "⌥"
        }
        if flags.contains(.shift) {
            carbonMods |= UInt32(shiftKey)
            label += "⇧"
        }
        if flags.contains(.command) {
            carbonMods |= UInt32(cmdKey)
            label += "⌘"
        }
        label += keyLabel

        return ShortcutBinding(keyCode: keyCode, carbonModifiers: carbonMods, displayLabel: label)
    }

    static func keyName(for keyCode: UInt32) -> String? {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
            27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
            37: "L", 38: "J", 40: "K", 45: "N", 46: "M",
            48: "Tab", 49: "Space", 50: "`",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
        ]
        return map[keyCode]
    }
}

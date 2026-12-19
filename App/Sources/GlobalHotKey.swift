import Carbon.HIToolbox
import TapboardCore

/// One system-wide key combination (the pause shortcut), through Carbon's hot keys: they need no
/// permission and don't see other keys.
@MainActor
final class GlobalHotKey {
    static let shared = GlobalHotKey()
    var action: (() -> Void)?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func set(_ combo: KeyCombo?) {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let combo else { return }
        installHandler()
        var modifiers: UInt32 = 0
        if combo.modifiers.contains(.command) { modifiers |= UInt32(cmdKey) }
        if combo.modifiers.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if combo.modifiers.contains(.option) { modifiers |= UInt32(optionKey) }
        if combo.modifiers.contains(.control) { modifiers |= UInt32(controlKey) }
        let id = EventHotKeyID(signature: OSType(0x7461_7062), id: 1) // 'tapb'
        RegisterEventHotKey(UInt32(combo.keyCode), modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in GlobalHotKey.shared.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}

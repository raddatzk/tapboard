import Carbon.HIToolbox
import Foundation
import TapboardCore

/// Finds the key that types a character on the current keyboard layout. Profiles name keys by
/// character (`cmd+z`), while key events carry the position of a key: on a German layout the
/// ANSI code for `z` types `y`, and the one for `]` types `+` (field report, 19 Dec 2026: a
/// browser preset's "forward" zoomed in). Public Text Input Sources API, read on the main actor.
@MainActor
public enum KeyboardLayout {
    private static var cache: (layout: String, codes: [Character: (UInt16, shift: Bool, option: Bool)], caps: [UInt16: String])?

    /// The key code, and whether shift or option is needed, for `combo`'s key on the current layout;
    /// nil for named keys (arrows, F-keys, keypad) and characters the layout can't type.
    static func resolve(_ combo: KeyCombo) -> (keyCode: UInt16, shift: Bool, option: Bool)? {
        guard combo.key.count == 1, let character = combo.key.first else { return nil }
        return codes()[character]
    }

    /// What to press for `combo` on the current layout, e.g. `⌥⌘5` for `cmd+[` on German: the
    /// modifiers the character needs and the key's own character. Nil off the main thread and for
    /// named keys.
    nonisolated static func label(_ combo: KeyCombo) -> String? {
        guard Thread.isMainThread else { return nil }
        return MainActor.assumeIsolated {
            guard let resolved = resolve(combo), let cap = keyCaps[resolved.keyCode] else { return nil }
            var modifiers = combo.modifiers
            if resolved.shift { modifiers.insert(.shift) }
            if resolved.option { modifiers.insert(.option) }
            return KeyCombo.label(modifiers: modifiers, key: cap.uppercased())
        }
    }

    /// Installs `label` as `KeyCombo.description`'s layout lookup.
    public static func install() { KeyCombo.layoutLabel = { label($0) } }

    /// The character each key types without modifiers, for its label.
    private static var keyCaps: [UInt16: String] { _ = codes(); return cache?.caps ?? [:] }

    private static func codes() -> [Character: (UInt16, shift: Bool, option: Bool)] {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return [:] }
        let id = property(source, kTISPropertyInputSourceID).map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? ""
        if let cache, cache.layout == id { return cache.codes }
        var codes: [Character: (UInt16, shift: Bool, option: Bool)] = [:]
        var caps: [UInt16: String] = [:]
        if let data = property(source, kTISPropertyUnicodeKeyLayoutData) {
            let layoutData = Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue() as Data
            layoutData.withUnsafeBytes { raw in
                guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
                // Plain keys first, then with shift, then with option (`]` is option-6 on German).
                for (shift, option) in [(false, false), (true, false), (false, true)] {
                    for code in UInt16(0)..<UInt16(0x80) {
                        guard let typed = type(code, shift: shift, option: option, layout: layout) else { continue }
                        if !shift, !option { caps[code] = typed }
                        guard let character = typed.lowercased().first, codes[character] == nil else { continue }
                        codes[character] = (code, shift, option)
                    }
                }
            }
        }
        cache = (id, codes, caps)
        return codes
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> UnsafeMutableRawPointer? {
        TISGetInputSourceProperty(source, key)
    }

    private static func type(_ code: UInt16, shift: Bool, option: Bool, layout: UnsafePointer<UCKeyboardLayout>) -> String? {
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let modifiers = (shift ? UInt32(shiftKey >> 8) & 0xFF : 0) | (option ? UInt32(optionKey >> 8) & 0xFF : 0)
        let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
        guard status == noErr, length == 1 else { return nil }
        let string = String(utf16CodeUnits: chars, count: length)
        // Printable characters only: no control codes, no function-key glyphs from the private use area.
        guard let scalar = string.unicodeScalars.first, scalar.value >= 0x21, scalar.value != 0x7F,
              !(0xE000...0xF8FF).contains(scalar.value) else { return nil }
        return string
    }
}

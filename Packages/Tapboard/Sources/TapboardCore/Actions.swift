import Foundation

/// What a zone does when it fires (CONCEPT.md "Concepts": Action). Pure data: `ActionRunner` in
/// the app performs it. Written in profiles as a string for built-ins (`mute`) or as a one-key
/// object (`{ key: "cmd+c" }`, `{ shortcut: "Name" }`, `{ shell: "…" }`, `{ applescript: "…" }`,
/// `{ url: "…" }`, `{ js: "…" }`), which may also carry a `name:`.
public indirect enum Action: Hashable, Sendable {
    case builtin(Builtin)
    case key(KeyCombo)
    /// A shortcut of the Shortcuts app, by name.
    case shortcut(String)
    /// A command for `/bin/zsh -c`.
    case shell(String)
    case appleScript(String)
    case url(String)
    /// JavaScript, run by the script engine (CONCEPT.md "Scripted actions").
    case script(String)
    /// An action with a name of the person's own. Made with `named(_:)`, which never nests names;
    /// whoever asks what an action does (rather than what it is called) looks at `unnamed`.
    case named(String, Action)

    public enum Builtin: String, CaseIterable, Hashable, Sendable {
        case mute, playPause, nextTrack, previousTrack
        case volumeUp, volumeDown, brightnessUp, brightnessDown, keyboardLightUp, keyboardLightDown
    }

    /// The name the person gave it, if any.
    public var name: String? {
        if case let .named(name, _) = self { name } else { nil }
    }

    /// The action itself, without its own name.
    public var unnamed: Action {
        if case let .named(_, action) = self { action.unnamed } else { self }
    }

    public var isBuiltin: Bool {
        if case .builtin = self { true } else { false }
    }

    /// The same action under this name; nil or a blank name takes the name away. Built-ins keep
    /// their own: their HUD says what happened ("Muted", "Sound on").
    public func named(_ name: String?) -> Action {
        let action = unnamed
        guard let name, name.contains(where: { !$0.isWhitespace }) else { return action }
        return action.isBuiltin ? action : .named(name, action)
    }

    /// A short name for the HUD.
    public var title: String {
        switch self {
        case let .builtin(b): b.title
        case let .key(combo): combo.description
        case let .shortcut(name): name
        case .shell: String(localized: "Shell command")
        case .appleScript: String(localized: "AppleScript")
        case .url(let url): url
        case .script: String(localized: "Script")
        case let .named(name, _): name
        }
    }

    /// Parses the profile form. `nil` for anything unknown, so a typo disables one action instead of
    /// a whole profile.
    public init?(profileValue value: Any) {
        if let name = value as? String {
            guard let builtin = Builtin(profileName: name) else { return nil }
            self = .builtin(builtin)
            return
        }
        guard var object = value as? [String: Any] else { return nil }
        if let name = object.removeValue(forKey: "name") {
            guard let action = Action(profileValue: object) else { return nil }
            self = action.named("\(name)")
            return
        }
        guard object.count == 1, let (kind, argument) = object.first,
              let text = argument as? String else { return nil }
        switch kind.lowercased() {
        case "key", "keys": guard let combo = KeyCombo(text) else { return nil }; self = .key(combo)
        case "shortcut": self = .shortcut(text)
        case "shell": self = .shell(text)
        case "applescript": self = .appleScript(text)
        case "url", "open": self = .url(text)
        case "js", "script": self = .script(text)
        default: return nil
        }
    }
}

extension Action.Builtin {
    /// Accepts the camelCase name and a few spellings people will write (`play-pause`, `next`).
    public init?(profileName: String) {
        let key = profileName.lowercased().filter { $0.isLetter }
        let aliases: [String: Action.Builtin] = [
            "mute": .mute, "togglemute": .mute,
            "playpause": .playPause, "play": .playPause, "pause": .playPause,
            "nexttrack": .nextTrack, "next": .nextTrack, "previoustrack": .previousTrack, "previous": .previousTrack,
            "volumeup": .volumeUp, "volumedown": .volumeDown,
            "brightnessup": .brightnessUp, "brightnessdown": .brightnessDown,
            "keyboardlightup": .keyboardLightUp, "keyboardlightdown": .keyboardLightDown,
        ]
        guard let builtin = aliases[key] else { return nil }
        self = builtin
    }

    public var title: String {
        switch self {
        case .mute: String(localized: "Mute")
        case .playPause: String(localized: "Play/Pause")
        case .nextTrack: String(localized: "Next track")
        case .previousTrack: String(localized: "Previous track")
        case .volumeUp: String(localized: "Volume up")
        case .volumeDown: String(localized: "Volume down")
        case .brightnessUp: String(localized: "Brighter")
        case .brightnessDown: String(localized: "Darker")
        case .keyboardLightUp: String(localized: "Keyboard light up")
        case .keyboardLightDown: String(localized: "Keyboard light down")
        }
    }
}

/// A key with modifiers, written like `cmd+shift+4`, `left`, `space`, `f5`. Holds the virtual key
/// code (ANSI layout, from HIToolbox Events.h) so the runner only posts events.
public struct KeyCombo: Hashable, Sendable, CustomStringConvertible {
    public enum Modifier: String, CaseIterable, Hashable, Sendable {
        case command, shift, option, control, function
    }

    public let key: String
    public let keyCode: UInt16
    public let modifiers: Set<Modifier>

    public init?(_ text: String) {
        var modifiers: Set<Modifier> = []
        var key: String?
        for raw in text.lowercased().split(separator: "+", omittingEmptySubsequences: false) {
            let part = raw.trimmingCharacters(in: .whitespaces)
            if let modifier = Self.modifierNames[part] {
                modifiers.insert(modifier)
            } else if key == nil, !part.isEmpty {
                key = part
            } else if part.isEmpty, key == nil, text.hasSuffix("+") {
                key = "=" // "cmd++" is ambiguous; nobody writes it, but don't crash on it
            } else {
                return nil
            }
        }
        guard let key, let code = Self.keyCodes[Self.keyAliases[key] ?? key] else { return nil }
        self.key = Self.keyAliases[key] ?? key
        self.keyCode = code
        self.modifiers = modifiers
    }

    public var description: String {
        if let label = Self.layoutLabel?(self) { return label }
        return Self.label(modifiers: modifiers, key: keyLabel)
    }

    /// The keys to press on the current keyboard layout (`⌥⌘5` for `cmd+[` on German), set by the
    /// app (`ActionRunner`): reading the layout needs Text Input Sources, which this module can't
    /// use. Nil or a nil result: the ANSI key's name.
    nonisolated(unsafe) public static var layoutLabel: ((KeyCombo) -> String?)?

    public static func label(modifiers: Set<Modifier>, key: String) -> String {
        let symbols: [(Modifier, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"), (.function, "fn ")]
        return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + key
    }

    /// A key pressed on the keyboard (the key recorder in the app); nil for keys tapboard can't post.
    public init?(keyCode: UInt16, modifiers: Set<Modifier>) {
        guard let name = Self.keyNames[keyCode] else { return nil }
        self.key = name
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    private static let keyNames: [UInt16: String] = Dictionary(keyCodes.map { ($0.value, $0.key) }) { a, _ in a }

    /// The form profiles use, e.g. `cmd+shift+4`; `KeyCombo(profileText)` reads it back.
    public var profileText: String {
        let names: [(Modifier, String)] = [(.control, "ctrl"), (.option, "opt"), (.shift, "shift"), (.command, "cmd"), (.function, "fn")]
        return (names.filter { modifiers.contains($0.0) }.map(\.1) + [key]).joined(separator: "+")
    }

    /// The key as printed on a keyboard: `⌫`, `←`, `7` for keypad 7.
    public var keyLabel: String {
        let names: [String: String] = [
            "delete": "⌫", "forwarddelete": "⌦", "return": "↩", "kpenter": "⌅", "space": String(localized: "Space"), "tab": "⇥",
            "escape": String(localized: "Esc"), "left": "←", "right": "→", "up": "↑", "down": "↓", "home": "↖", "end": "↘",
            "pageup": "⇞", "pagedown": "⇟", "clear": String(localized: "Clear"),
        ]
        if let name = names[key] { return name }
        if key.hasPrefix("kp") { return String(key.dropFirst(2)) }
        return key.uppercased()
    }

    private static let modifierNames: [String: Modifier] = [
        "cmd": .command, "command": .command, "⌘": .command,
        "shift": .shift, "⇧": .shift,
        "opt": .option, "option": .option, "alt": .option, "⌥": .option,
        "ctrl": .control, "control": .control, "⌃": .control,
        "fn": .function,
    ]

    private static let keyAliases: [String: String] = [
        "enter": "return", "esc": "escape", "backspace": "delete", "del": "forwarddelete",
        "arrowleft": "left", "arrowright": "right", "arrowup": "up", "arrowdown": "down",
        "plus": "=", "minus": "-", "spacebar": "space", "pgup": "pageup", "pgdown": "pagedown",
    ]

    /// kVK_* virtual key codes.
    static let keyCodes: [String: UInt16] = {
        var codes: [String: UInt16] = [
            "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
            "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
            "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18,
            "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20,
            "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29,
            "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "`": 0x32,
            "return": 0x24, "tab": 0x30, "space": 0x31, "delete": 0x33, "escape": 0x35,
            "forwarddelete": 0x75, "home": 0x73, "end": 0x77, "pageup": 0x74, "pagedown": 0x79,
            "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
        ]
        let fKeys: [UInt16] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F,
                               0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]
        for (i, code) in fKeys.enumerated() { codes["f\(i + 1)"] = code }
        // The keypad (kVK_ANSI_Keypad*): the numpad layout sends these, so spreadsheets see real keypad keys.
        let keypad: [String: UInt16] = [
            "kp0": 0x52, "kp1": 0x53, "kp2": 0x54, "kp3": 0x55, "kp4": 0x56, "kp5": 0x57, "kp6": 0x58,
            "kp7": 0x59, "kp8": 0x5B, "kp9": 0x5C, "kp.": 0x41, "kp*": 0x43, "kp+": 0x45, "kp/": 0x4B,
            "kp-": 0x4E, "kpenter": 0x4C, "kp=": 0x51, "clear": 0x47,
        ]
        codes.merge(keypad) { $1 }
        return codes
    }()
}


import Foundation
import TapboardCore
import Yams

/// Keys an app's people use, offered first in the action library while editing a profile for that
/// app (`presets/_app-shortcuts/<app>.yaml`).
public struct AppShortcuts: Hashable, Sendable {
    public struct Shortcut: Hashable, Sendable {
        /// The English name.
        public var name: String
        /// Translations by language code (`de`), from `name: { en: Back, de: Zurück }`.
        public var names: [String: String] = [:]
        public var key: KeyCombo

        /// The name in the first of `languages` (`de-DE` matches `de`) that has one, else English.
        public func name(in languages: [String]) -> String {
            for language in languages {
                let code = language.lowercased()
                if let name = names[code] ?? names[String(code.prefix { $0 != "-" && $0 != "_" })] { return name }
            }
            return name
        }
    }

    /// Bundle identifiers.
    public var apps: [String]
    public var shortcuts: [Shortcut]
    public var warnings: [String] = []

    public init(yaml: String) throws {
        guard let map = try Yams.load(yaml: yaml) as? [String: Any] else { throw Profile.ReadError.notAMapping }
        apps = (map["apps"] as? [Any] ?? []).map { "\($0)" }
        shortcuts = []
        if apps.isEmpty { warnings.append("no apps:") }
        for (i, item) in (map["shortcuts"] as? [Any] ?? []).enumerated() {
            guard let entry = item as? [String: Any], let rawName = entry["name"], let text = entry["key"].map({ "\($0)" }) else {
                warnings.append("shortcut \(i + 1): needs name: and key:")
                continue
            }
            // A plain name, or names by language with English required: { en: Back, de: Zurück }.
            var names: [String: String] = [:]
            if let translations = rawName as? [String: Any] {
                names = Dictionary(uniqueKeysWithValues: translations.map { ($0.key.lowercased(), "\($0.value)") })
            }
            guard let name = names.isEmpty ? "\(rawName)" : names["en"] else {
                warnings.append("shortcut \(i + 1): name: needs en:")
                continue
            }
            names["en"] = nil
            guard let key = KeyCombo(text) else {
                warnings.append("shortcut \(i + 1) “\(name)”: unknown key “\(text)”")
                continue
            }
            shortcuts.append(Shortcut(name: name, names: names, key: key))
        }
        if shortcuts.isEmpty { warnings.append("no shortcuts:") }
        for key in map.keys where !["apps", "shortcuts"].contains(key) { warnings.append("unknown key “\(key)”") }
    }

    public func applies(to bundleID: String) -> Bool {
        apps.contains { $0.lowercased() == bundleID.lowercased() }
    }
}

/// Apps that read the trackpad too (`presets/_conflicts/tools.yaml`): a name matches a running
/// app whose name is that name, or whose bundle identifier has it as one part, ignoring case.
public struct ConflictList: Hashable, Sendable {
    public var tools: [String]
    public var warnings: [String] = []

    public init(yaml: String) throws {
        guard let map = try Yams.load(yaml: yaml) as? [String: Any] else { throw Profile.ReadError.notAMapping }
        tools = (map["tools"] as? [Any] ?? []).map { "\($0)" }.filter { !$0.isEmpty }
        if tools.isEmpty { warnings.append("no tools:") }
        for key in map.keys where key != "tools" { warnings.append("unknown key “\(key)”") }
    }

    /// Whether a running app (name, bundle identifier) is one of the tools.
    public func matches(name: String, bundleID: String) -> Bool {
        let parts = bundleID.lowercased().split(separator: ".")
        return tools.contains { tool in
            name.caseInsensitiveCompare(tool) == .orderedSame || parts.contains { $0 == tool.lowercased() }
        }
    }
}

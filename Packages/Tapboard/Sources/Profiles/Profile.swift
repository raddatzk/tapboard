import Foundation
import TapboardCore
import Yams

/// A profile file (CONCEPT.md "Profiles"): which apps it is for, what it builds on, and the zones it
/// changes. Zones it doesn't mention come from what it `extends` ("default": the Layout tab).
public struct Profile: Hashable, Sendable {
    public var name: String
    /// Bundle identifiers of the apps that pick this profile.
    public var match: [String]
    /// The profile this one builds on; "default" (the Layout tab) if not given.
    public var extends: String
    /// Only the zones this profile sets.
    public var layout: Layout
    /// Problems found while reading: unknown keys, actions or controls. They disable the one zone
    /// or action, never the whole profile.
    public var warnings: [String]
    public var file: URL?
    /// Script files it loads (`{ jsFile: "name.js" }`), relative to its folder.
    public var scriptFiles: [String] = []
    /// What each of those files held when the profile was read, so writing the profile back keeps
    /// `{ jsFile: }` instead of copying the script into it.
    public var scriptSources: [String: String] = [:]

    public init(name: String, match: [String] = [], extends: String = "default", layout: Layout = Layout(),
                warnings: [String] = [], file: URL? = nil) {
        self.name = name
        self.match = match
        self.extends = extends
        self.layout = layout
        self.warnings = warnings
        self.file = file
    }

    public enum ReadError: Error, CustomStringConvertible {
        case notYAML(String)
        case notAMapping
        case missingName

        public var description: String {
            switch self {
            case let .notYAML(message): "not valid YAML: \(message)"
            case .notAMapping: "the file should start with keys like name:, match: and zones:"
            case .missingName: "the profile has no name:"
            }
        }
    }

    /// Reads one profile from YAML.
    public init(yaml: String, file: URL? = nil) throws {
        let root: Any?
        do { root = try Yams.load(yaml: yaml) } catch { throw ReadError.notYAML("\(error)") }
        guard let map = root as? [String: Any] else { throw ReadError.notAMapping }
        guard let name = map["name"].map({ "\($0)" }), !name.isEmpty else { throw ReadError.missingName }
        var reader = ZoneReader(folder: file?.deletingLastPathComponent())
        var layout = reader.layout(from: map["zones"])
        if let grid = map["grid"] { layout.pages = reader.pages(from: grid) }
        if let glyphs = map["glyphs"] { layout.glyphs = reader.glyphs(from: glyphs) }
        for key in map.keys where !["name", "match", "extends", "zones", "grid", "glyphs"].contains(key) {
            reader.warnings.append("unknown key “\(key)”")
        }
        let match: [String] = switch map["match"] {
        case let list as [Any]: list.map { "\($0)" }
        case let single as String: [single]
        default: []
        }
        self.init(name: name, match: match, extends: (map["extends"] as? String) ?? "default",
                  layout: layout, warnings: reader.warnings, file: file)
        scriptFiles = reader.scriptFiles
        scriptSources = reader.scriptSources
    }
}

/// Turns the `zones:` mapping into a layout, collecting warnings instead of failing.
struct ZoneReader {
    var warnings: [String] = []
    /// Where `jsFile:` scripts are looked up: the profile's folder.
    var folder: URL?
    var scriptFiles: [String] = []
    var scriptSources: [String: String] = [:]

    init(folder: URL? = nil) {
        self.folder = folder
    }

    mutating func layout(from value: Any?) -> Layout {
        var layout = Layout()
        guard let value else { return layout }
        guard let zones = value as? [String: Any] else {
            warnings.append("zones: should be a mapping")
            return layout
        }
        for (key, value) in zones.sorted(by: { $0.key < $1.key }) {
            if let edge = Edge(rawValue: key) {
                let zone = if let split = splitZone(value, on: edge) { split } else { edgeZone(value, at: key) }
                if let zone { layout.edges[edge] = zone }
            } else if let corner = corner(named: key) {
                if let zone = cornerZone(value, at: key) { layout.corners[corner] = zone }
            } else {
                warnings.append("unknown zone “\(key)” (left, right, top, bottom, corner.topLeft, …)")
            }
        }
        return layout
    }

    /// `glyphs: { M: { url: "message://" }, T: { shell: "open -a Terminal" } }`: letters drawn with Fn held.
    mutating func glyphs(from value: Any) -> [String: Action] {
        guard let raw = value as? [AnyHashable: Any] else {
            warnings.append("glyphs: expected a mapping of letters to actions")
            return [:]
        }
        // YAML 1.1 reads a bare Y or N as a boolean.
        let map = Dictionary(raw.map { key, value in ((key.base as? Bool).map { $0 ? "Y" : "N" } ?? "\(key.base)", value) }) { a, _ in a }
        var glyphs: [String: Action] = [:]
        for (letter, raw) in map.sorted(by: { $0.key < $1.key }) {
            let key = letter.uppercased()
            guard Glyphs.templates[key] != nil else {
                warnings.append("glyphs: “\(letter)” is not a letter A–Z")
                continue
            }
            if let action = action(raw, at: "glyphs.\(letter)") { glyphs[key] = action }
        }
        return glyphs
    }

    /// `grid:` for a dedicated trackpad: `numpad`, one page `{ columns, rows, cells, controls }`, or
    /// several: `{ pages: [page, …] }` (or just a list of pages), switched by a two-finger swipe.
    mutating func pages(from value: Any) -> [Grid] {
        let list: [Any]
        if let pages = value as? [Any] {
            list = pages
        } else if let map = value as? [String: Any], let pages = map["pages"] as? [Any] {
            list = pages
        } else {
            list = [value]
        }
        return list.enumerated().compactMap { index, page in
            grid(from: page, at: list.count > 1 ? "grid page \(index + 1)" : "grid")
        }
    }

    /// One page: `{ columns: 4, rows: 2, cells: [[{ key: "1" }, mute, …], …], controls: […] }`.
    mutating func grid(from value: Any, at key: String = "grid") -> Grid? {
        if let name = value as? String, name.lowercased() == "numpad" { return .numpad }
        guard let map = value as? [String: Any] else {
            warnings.append("\(key): needs cells: (a list of rows), controls:, or the name numpad")
            return nil
        }
        let rows = map["cells"] as? [[Any]] ?? []
        let rawControls = map["controls"] as? [Any] ?? []
        guard !rows.isEmpty || !rawControls.isEmpty else {
            warnings.append("\(key): needs cells: (a list of rows), controls:, or the name numpad")
            return nil
        }
        let columns = (map["columns"] as? Int) ?? rows.map(\.count).max() ?? 1
        let cells: [[Action?]] = rows.enumerated().map { r, row in
            row.enumerated().map { c, raw in
                if raw is NSNull || (raw as? String) == "" { return nil }
                return action(raw, at: "\(key) row \(r + 1) cell \(c + 1)")
            }
        }
        let rowCount = (map["rows"] as? Int) ?? max(rows.count, 1)
        let controls = rawControls.enumerated().compactMap { i, raw in
            control(raw, at: "\(key) control \(i + 1)", columns: columns, rows: rowCount)
        }
        let name = map["name"].map { "\($0)" }
        return Grid(columns: columns, rows: rowCount, cells: cells, controls: controls, name: name)
    }

    /// `{ fader: volume, at: [3, 0], size: [1, 3] }` or `{ xy: { x: { cc: 20 }, y: { cc: 21 } }, at: …, size: … }`.
    private mutating func control(_ value: Any, at key: String, columns: Int, rows: Int) -> GridControl? {
        guard let map = value as? [String: Any] else {
            warnings.append("\(key): expected fader: or xy: with at: and size:")
            return nil
        }
        let at = (map["at"] as? [Any])?.compactMap { number($0).map(Int.init) } ?? [0, 0]
        let size = (map["size"] as? [Any])?.compactMap { number($0).map(Int.init) } ?? [1, 1]
        guard at.count == 2, size.count == 2, at[0] >= 0, at[1] >= 0, size[0] >= 1, size[1] >= 1,
              at[0] + size[0] <= columns, at[1] + size[1] <= rows else {
            warnings.append("\(key): at: [column, row] and size: [columns, rows] must lie inside the \(columns) × \(rows) grid")
            return nil
        }
        let channel = Int(number(map["channel"]) ?? 1)
        let kind: GridControl.Kind
        if let fader = map["fader"] {
            guard let output = output(fader, channel: channel, at: key) else { return nil }
            kind = .fader(output)
        } else if let xy = map["xy"] as? [String: Any], let rawX = xy["x"], let rawY = xy["y"] {
            let xyChannel = Int(number(xy["channel"]) ?? Double(channel))
            guard let x = output(rawX, channel: xyChannel, at: "\(key).x"),
                  let y = output(rawY, channel: xyChannel, at: "\(key).y") else { return nil }
            kind = .xy(x: x, y: y)
        } else {
            warnings.append("\(key): expected fader: (volume, brightness, keyboardLight or { cc: }) or xy: { x:, y: }")
            return nil
        }
        return GridControl(kind, column: at[0], row: at[1], width: size[0], height: size[1],
                           name: map["name"].map { "\($0)" })
    }

    /// A level name, `{ cc: 7, channel: 1 }`, `{ midi: { cc: 7 } }` or a bare controller number.
    private mutating func output(_ value: Any, channel: Int, at key: String) -> GridControl.Output? {
        if let text = value as? String, let level = Level(profileName: text) { return .level(level) }
        var map = value as? [String: Any]
        if let inner = map?["midi"] as? [String: Any] { map = inner }
        let controller = Int(number(map?["cc"] ?? value) ?? -1)
        let channel = Int(number(map?["channel"]) ?? Double(channel))
        guard (0...127).contains(controller), (1...16).contains(channel) else {
            warnings.append("\(key): expected volume, brightness, keyboardLight or { cc: 0–127, channel: 1–16 }")
            return nil
        }
        return .midi(controller: controller, channel: channel)
    }

    private func corner(named key: String) -> Corner? {
        let name = key.hasPrefix("corner.") ? String(key.dropFirst("corner.".count)) : key
        return Corner.allCases.first { $0.rawValue.lowercased() == name.lowercased() }
    }

    /// `right: { lower: volume, upper: off }`, or `left:`/`right:` on the top and bottom edges; a half
    /// left out is off. nil if the value names no halves; with a half that can't be read the
    /// edge stays unset, like any other zone with a mistake.
    private mutating func splitZone(_ value: Any, on edge: Edge) -> EdgeZone?? {
        guard let map = value as? [String: Any], map["control"] == nil else { return nil }
        let names = EdgeHalf.allCases.map { $0.profileName(on: edge) }
        guard names.contains(where: { map[$0] != nil }) else { return nil }
        for key in map.keys.sorted() where !names.contains(key) { warnings.append("\(edge.rawValue): unknown key “\(key)”") }
        var halves: [EdgeZone] = []
        for name in names {
            guard let raw = map[name] else { halves.append(.off); continue }
            guard let zone = edgeZone(raw, at: "\(edge.rawValue).\(name)") else { return .some(nil) }
            halves.append(zone)
        }
        return .split(lower: halves[0], upper: halves[1])
    }

    private mutating func edgeZone(_ value: Any, at key: String) -> EdgeZone? {
        // YAML 1.1 reads a bare `off` (and `no`, `false`) as a boolean.
        if let flag = value as? Bool, !flag { return .off }
        if let text = value as? String, text == "off" { return .off }
        if let text = value as? String, let level = Level(profileName: text) { return .level(level) }
        if let text = value as? String, let source = HistorySource(profileName: text) { return .history(source) }
        guard let map = value as? [String: Any] else {
            warnings.append("\(key): expected a mapping with control:")
            return nil
        }
        let control = (map["control"] as? Bool) == false ? "off" : (map["control"] as? String)?.lowercased() ?? ""
        let detent = number(map["detent"])
        if let level = Level(profileName: control) { return .level(level) }
        if let source = HistorySource(profileName: control) { return .history(source) }
        switch control {
        case "off":
            return .off
        case "slider", "jog", "stepper", "swipe":
            if control == "slider", let text = map["action"] as? String, let level = Level(profileName: text) {
                return .level(level)
            }
            guard let (forward, backward) = directional(map, at: key) else { return nil }
            if control == "swipe" { return .swipe(forward: forward, backward: backward, distanceMM: number(map["distance"])) }
            return .stepper(forward: forward, backward: backward, detentMM: detent ?? (control == "jog" ? 2 : 4))
        case "midi":
            let controller = Int(number(map["cc"]) ?? -1), channel = Int(number(map["channel"]) ?? 1)
            guard (0...127).contains(controller), (1...16).contains(channel) else {
                warnings.append("\(key): midi needs cc: 0–127 and channel: 1–16")
                return nil
            }
            return .midi(controller: controller, channel: channel)
        default:
            warnings.append("\(key): unknown control “\(control)” (slider, jog, swipe, volume, brightness, keyboardLight, midi, clipboard, windows, off)")
            return nil
        }
    }

    /// `forward:`/`backward:` (or `up:`/`down:`) actions, either at the zone or inside a one-key
    /// action: `action: { key: { backward: "left", forward: "right" } }`.
    private mutating func directional(_ map: [String: Any], at key: String) -> (Action, Action)? {
        func pair(_ m: [String: Any]) -> (Any, Any)? {
            if let f = m["forward"] ?? m["up"] ?? m["next"], let b = m["backward"] ?? m["down"] ?? m["previous"] { return (f, b) }
            return nil
        }
        var raw: (Any, Any)?
        if let direct = pair(map) {
            raw = direct
        } else if let action = map["action"] as? [String: Any], action.count == 1,
                  let (kind, inner) = action.first, let innerMap = inner as? [String: Any], let p = pair(innerMap) {
            raw = ([kind: p.0], [kind: p.1])
        } else if let name = map["action"] as? String, name.lowercased().filter(\.isLetter) == "tracks" {
            return (.builtin(.nextTrack), .builtin(.previousTrack))
        }
        guard let (f, b) = raw else {
            warnings.append("\(key): needs forward:/backward: (or up:/down:) actions")
            return nil
        }
        guard let forward = action(f, at: key), let backward = action(b, at: key) else { return nil }
        return (forward, backward)
    }

    private mutating func cornerZone(_ value: Any, at key: String) -> CornerZone? {
        guard let map = value as? [String: Any] else {
            warnings.append("\(key): expected tap:, double:, long: or hold:")
            return nil
        }
        var zone = CornerZone()
        for (gesture, raw) in map {
            switch gesture {
            case "tap", "single": zone.tap = action(raw, at: "\(key).\(gesture)")
            case "double": zone.double = action(raw, at: "\(key).\(gesture)")
            case "long": zone.long = action(raw, at: "\(key).\(gesture)")
            case "hold":
                let text = (raw as? String) ?? ((raw as? [String: Any])?["key"] as? String)
                if let text, let combo = KeyCombo(text) { zone.hold = combo } else {
                    warnings.append("\(key).hold: expected a key like \"space\"")
                }
            case "patterns", "rhythms":
                guard let patterns = raw as? [String: Any] else {
                    warnings.append("\(key).patterns: expected a mapping like \"..-\": action")
                    continue
                }
                for (pattern, value) in patterns.sorted(by: { $0.key < $1.key }) {
                    addPattern(pattern, value, to: &zone, at: key)
                }
            case _ where CornerZone.isPattern(gesture):
                addPattern(gesture, raw, to: &zone, at: key)
            default: warnings.append("\(key): unknown gesture “\(gesture)” (tap, double, long, hold, patterns)")
            }
        }
        if !zone.patterns.isEmpty, zone.hold != nil {
            warnings.append("\(key): hold: does not work together with patterns; it is ignored")
            zone.hold = nil
        }
        return zone
    }

    /// A rhythm: `.` short, `-` long, e.g. `"..-"`.
    private mutating func addPattern(_ pattern: String, _ value: Any, to zone: inout CornerZone, at key: String) {
        guard CornerZone.isPattern(pattern) else {
            warnings.append("\(key): “\(pattern)” is no rhythm (use . for short and - for long, up to 8)")
            return
        }
        if let action = action(value, at: "\(key).\(pattern)") { zone.patterns[pattern] = action }
    }

    mutating func action(_ value: Any, at key: String) -> Action? {
        var map = value as? [String: Any]
        let name = map?.removeValue(forKey: "name").map { "\($0)" }
        if let map, map.count == 1, let (kind, raw) = map.first, ["jsfile", "scriptfile"].contains(kind.lowercased()) {
            return scriptFile(raw, at: key)?.named(name)
        }
        if let action = Action(profileValue: value) { return action }
        warnings.append("\(key): unknown action \(Self.describe(value))")
        return nil
    }

    /// `{ jsFile: "pomodoro.js" }`: the script is read when the profile loads (the folder watcher
    /// reloads on a change), so a preset can ship its scripts as files next to it.
    private mutating func scriptFile(_ raw: Any, at key: String) -> Action? {
        guard let name = raw as? String, !name.isEmpty, !name.contains("..") else {
            warnings.append("\(key): jsFile: expects a file name next to the profile")
            return nil
        }
        guard let folder, let source = try? String(contentsOf: folder.appending(path: name), encoding: .utf8) else {
            warnings.append("\(key): script file “\(name)” not found")
            return nil
        }
        if !scriptFiles.contains(name) { scriptFiles.append(name) }
        scriptSources[name] = source
        return .script(source)
    }

    func number(_ value: Any?) -> Double? {
        switch value {
        case let d as Double: d
        case let i as Int: Double(i)
        case let s as String: Double(s)
        default: nil
        }
    }

    private static func describe(_ value: Any) -> String {
        if let s = value as? String { return "“\(s)”" }
        return "\(value)"
    }
}

extension Level {
    init?(profileName: String) {
        switch profileName.lowercased().filter(\.isLetter) {
        case "volume": self = .volume
        case "brightness", "displaybrightness": self = .brightness
        case "keyboardlight", "keyboardbrightness", "backlight": self = .keyboardLight
        default: return nil
        }
    }
}

extension HistorySource {
    init?(profileName: String) {
        switch profileName.lowercased().filter(\.isLetter) {
        case "clipboard", "clipboardhistory", "pasteboard": self = .clipboard
        case "windows", "window", "windowswitcher": self = .windows
        default: return nil
        }
    }
}

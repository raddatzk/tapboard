import Foundation
import TapboardCore
import Yams

/// Writes a profile back as YAML, in the form `Profile(yaml:)` reads (CONCEPT.md "Settings and zone
/// editor": the app edits profiles). Comments in the original file are not kept: the app warns
/// before it overwrites a file that has some.
extension Profile {
    public var yaml: String {
        var root: [(Node, Node)] = [(.text("name"), .text(name))]
        if !match.isEmpty { root.append((.text("match"), Node(match.map(Node.text)))) }
        if extends.lowercased() != "default" { root.append((.text("extends"), .text(extends))) }
        let writer = ZoneWriter(scriptSources: scriptSources)
        let zones = writer.zones(layout)
        if !zones.isEmpty { root.append((.text("zones"), Node(zones))) }
        if !layout.pages.isEmpty { root.append((.text("grid"), writer.grid(layout.pages))) }
        if !layout.glyphs.isEmpty {
            root.append((.text("glyphs"), Node(layout.glyphs.sorted { $0.key < $1.key }.map { (.text($0.key), writer.action($0.value)) })))
        }
        return (try? Yams.serialize(node: Node(root), width: -1, allowUnicode: true, sortKeys: false)) ?? "name: \(name)\n"
    }

    /// Whether a file has comments that writing it back would lose.
    public static func hasComments(_ yaml: String) -> Bool {
        yaml.split(separator: "\n").contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("#") || line.contains(" #")
        }
    }

    /// A file name for a new profile: the name without characters a file name can't hold.
    public static func fileName(for name: String) -> String {
        let cleaned = name.map { "/:\\".contains($0) ? "-" : $0 }.reduce("") { $0 + String($1) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned.isEmpty ? "Profile" : cleaned) + ".yaml"
    }
}

struct ZoneWriter {
    /// Script files by name and source; a script equal to one is written as `{ jsFile: }`.
    var scriptSources: [String: String]

    func zones(_ layout: Layout) -> [(Node, Node)] {
        var zones: [(Node, Node)] = []
        for edge in [Edge.left, .right, .top, .bottom] {
            if let zone = layout.edges[edge] { zones.append((.text(edge.rawValue), self.edge(zone, on: edge))) }
        }
        for corner in [Corner.topLeft, .topRight, .bottomLeft, .bottomRight] {
            if let zone = layout.corners[corner] { zones.append((.text("corner.\(corner.rawValue)"), self.corner(zone))) }
        }
        return zones
    }

    func edge(_ zone: EdgeZone, on edge: Edge) -> Node {
        switch zone {
        case .split:
            return Node(EdgeHalf.allCases.map { (.text($0.profileName(on: edge)), self.edge(zone[$0], on: edge)) })
        case .off:
            return Node([(.text("control"), .text("off"))])
        case let .level(level):
            return .text(level.rawValue)
        case let .history(source):
            return .text(source.rawValue)
        case let .stepper(forward, backward, detent):
            return Node([(.text("control"), .text("stepper")), (.text("forward"), action(forward)),
                         (.text("backward"), action(backward)), (.text("detent"), .number(detent))])
        case let .swipe(forward, backward, distance):
            var pairs: [(Node, Node)] = [(.text("control"), .text("swipe")), (.text("forward"), action(forward)),
                                         (.text("backward"), action(backward))]
            if let distance { pairs.append((.text("distance"), .number(distance))) }
            return Node(pairs)
        case let .midi(controller, channel):
            return Node([(.text("control"), .text("midi")), (.text("cc"), .number(Double(controller))),
                         (.text("channel"), .number(Double(channel)))])
        }
    }

    func corner(_ zone: CornerZone) -> Node {
        var pairs: [(Node, Node)] = []
        if let tap = zone.tap { pairs.append((.text("tap"), action(tap))) }
        if let double = zone.double { pairs.append((.text("double"), action(double))) }
        if let long = zone.long { pairs.append((.text("long"), action(long))) }
        if let hold = zone.hold { pairs.append((.text("hold"), .text(hold.profileText))) }
        if !zone.patterns.isEmpty {
            pairs.append((.text("patterns"), Node(zone.patterns.sorted { $0.key < $1.key }.map { (.text($0.key), action($0.value)) })))
        }
        return Node(pairs)
    }

    func action(_ action: Action) -> Node {
        func one(_ kind: String, _ value: String) -> Node { Node([(.text(kind), .text(value))]) }
        switch action {
        case let .builtin(builtin): return .text(builtin.rawValue)
        case let .key(combo): return one("key", combo.profileText)
        case let .shortcut(name): return one("shortcut", name)
        case let .shell(command): return one("shell", command)
        case let .appleScript(source): return one("applescript", source)
        case let .url(url): return one("url", url)
        case let .script(source):
            if let file = scriptSources.sorted(by: { $0.key < $1.key }).first(where: { $0.value == source })?.key {
                return one("jsFile", file)
            }
            return one("js", source)
        case let .named(name, action):
            guard case let .mapping(kind) = self.action(action) else { return self.action(action) }
            return Node(kind.map { ($0.key, $0.value) } + [(.text("name"), .text(name))])
        }
    }

    func grid(_ pages: [Grid]) -> Node {
        if pages == [.numpad] { return .text("numpad") }
        if pages.count == 1 { return page(pages[0]) }
        return Node([(.text("pages"), Node(pages.map(page)))])
    }

    func page(_ grid: Grid) -> Node {
        if grid == .numpad { return .text("numpad") }
        var pairs: [(Node, Node)] = []
        if let name = grid.name { pairs.append((.text("name"), .text(name))) }
        pairs.append((.text("columns"), .number(Double(grid.columns))))
        pairs.append((.text("rows"), .number(Double(grid.rows))))
        if !grid.cells.isEmpty {
            let rows = grid.cells.map { row in
                Node(row.map { $0.map(action) ?? Node("~", Tag(.null)) }, Tag(.seq), .flow)
            }
            pairs.append((.text("cells"), Node(rows)))
        }
        if !grid.controls.isEmpty { pairs.append((.text("controls"), Node(grid.controls.map(control)))) }
        return Node(pairs)
    }

    func control(_ control: GridControl) -> Node {
        var pairs: [(Node, Node)]
        switch control.kind {
        case let .fader(output):
            pairs = [(.text("fader"), self.output(output))]
        case let .xy(x, y):
            pairs = [(.text("xy"), Node([(.text("x"), output(x)), (.text("y"), output(y))]))]
        }
        func pair(_ a: Int, _ b: Int) -> Node { Node([.number(Double(a)), .number(Double(b))], Tag(.seq), .flow) }
        pairs.append((.text("at"), pair(control.column, control.row)))
        pairs.append((.text("size"), pair(control.width, control.height)))
        if let name = control.name { pairs.append((.text("name"), .text(name))) }
        return Node(pairs)
    }

    func output(_ output: GridControl.Output) -> Node {
        switch output {
        case let .level(level): .text(level.rawValue)
        case let .midi(controller, channel):
            Node([(.text("cc"), .number(Double(controller))), (.text("channel"), .number(Double(channel)))], Tag(.map), .flow)
        }
    }
}

extension Node {
    /// A string that reads back as the same string: plain where YAML would read it as text,
    /// quoted where it would read it as something else (`off`, `1`, `Y`), a block for several lines.
    static func text(_ string: String) -> Node {
        if string.contains("\n") { return Node(string, Tag(.str), .literal) }
        let plain = (try? Yams.load(yaml: string)) as? String
        return Node(string, Tag(.str), plain == string ? .plain : .doubleQuoted)
    }

    static func number(_ value: Double) -> Node {
        value == value.rounded() && abs(value) < 1e9
            ? Node(String(Int(value)), Tag(.int)) : Node(String(value), Tag(.float))
    }
}

extension Action {
    /// The action in profile YAML, e.g. `{ key: cmd+z }`: to remember it (recent actions).
    public var yaml: String {
        (try? Yams.serialize(node: ZoneWriter(scriptSources: [:]).action(self), width: -1, allowUnicode: true)) ?? ""
    }

    /// Reads an action written by `yaml`.
    public init?(yaml: String) {
        guard let value = try? Yams.load(yaml: yaml) else { return nil }
        var reader = ZoneReader()
        guard let action = reader.action(value, at: "action") else { return nil }
        self = action
    }
}

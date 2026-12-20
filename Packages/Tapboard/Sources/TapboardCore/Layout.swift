/// A system level an edge slider can drive.
public enum Level: String, CaseIterable, Hashable, Sendable {
    case volume, brightness, keyboardLight
}

/// What an edge does (CONCEPT.md "Concepts": Control).
public indirect enum EdgeZone: Hashable, Sendable {
    case off
    /// A slider over a system level, starting from its current value, 16 steps.
    case level(Level)
    /// One action per detent of `detentMM` along the edge, in either direction: a jog wheel
    /// (frames in a video editor) or a relative slider (zoom in/out).
    case stepper(forward: Action, backward: Action, detentMM: Double)
    /// One action per swipe, once the finger travelled `distanceMM` (nil: the tuning setting).
    case swipe(forward: Action, backward: Action, distanceMM: Double?)
    /// A MIDI control change, 0–127 across the slider's travel (CONCEPT.md v0.4).
    case midi(controller: Int, channel: Int)
    /// Scrub through recent clipboard items or the frontmost app's windows; the lift pastes or
    /// raises the one chosen (CONCEPT.md "History scrubbing").
    case history(HistorySource)
    /// Two halves with a control of their own, or none: a touch belongs to the half it starts in.
    /// Never nested; set halves through the subscript.
    case split(lower: EdgeZone, upper: EdgeZone)

    public var isOff: Bool { parts.allSatisfy { $0 == .off } }

    /// The halves of a split edge (lower first), otherwise the zone itself.
    public var parts: [EdgeZone] {
        if case let .split(lower, upper) = self { [lower, upper] } else { [self] }
    }

    public var isSplit: Bool { parts.count > 1 }

    /// What a half does; on a whole edge both are the edge itself. Setting one splits the edge.
    public subscript(half: EdgeHalf) -> EdgeZone {
        get { half == .lower ? parts.first! : parts.last! }
        set {
            self = half == .lower ? .split(lower: newValue, upper: self[.upper]) : .split(lower: self[.lower], upper: newValue)
        }
    }
}

/// A half of an edge: `lower` is the bottom half of a side edge and the left half of the top and
/// bottom edges (where `Surface.alongMM` starts).
public enum EdgeHalf: String, CaseIterable, Hashable, Sendable {
    case lower, upper

    /// The half's name in profiles.
    public func profileName(on edge: Edge) -> String {
        switch edge {
        case .left, .right: rawValue
        case .top, .bottom: self == .lower ? "left" : "right"
        }
    }
}

/// One half of one edge; a whole edge counts as its lower half.
public struct EdgeSpot: Hashable, Sendable {
    public let edge: Edge
    public let half: EdgeHalf

    public init(_ edge: Edge, _ half: EdgeHalf = .lower) {
        self.edge = edge
        self.half = half
    }
}

public enum HistorySource: String, CaseIterable, Hashable, Sendable {
    case clipboard, windows

    /// Distance per item.
    public var detentMM: Double { 6 }
}

/// What a corner does for each kind of tap. `hold` is a key held down while the finger rests
/// (push-to-talk); `long` fires once when the rest begins.
public struct CornerZone: Hashable, Sendable {
    public var tap: Action?
    public var double: Action?
    public var long: Action?
    public var hold: KeyCombo?
    /// Tap rhythms: `.` a short tap, `-` a long one (`"..-"`). With rhythms, the corner reads every
    /// touch as part of one: `tap` is `.`, `double` is `..`, `long` is `-`, and `hold` is not used.
    public var patterns: [String: Action]

    public init(tap: Action? = nil, double: Action? = nil, long: Action? = nil, hold: KeyCombo? = nil,
                patterns: [String: Action] = [:]) {
        self.tap = tap
        self.double = double
        self.long = long
        self.hold = hold
        self.patterns = patterns
    }

    public var isOff: Bool { tap == nil && double == nil && long == nil && hold == nil && patterns.isEmpty }

    /// The action for a rhythm.
    public func action(forPattern pattern: String) -> Action? {
        if let action = patterns[pattern] { return action }
        return switch pattern {
        case ".": tap
        case "..": double
        case "-": long
        default: nil
        }
    }

    /// Whether a string is a rhythm: only `.` and `-`, 1 to 8 of them.
    public static func isPattern(_ text: String) -> Bool {
        (1...8).contains(text.count) && text.allSatisfy { $0 == "." || $0 == "-" }
    }
    public static let off = CornerZone()
}

/// What every edge and corner does at the moment: the Layout tab of Settings, with the frontmost
/// app's profile on top.
public struct Layout: Hashable, Sendable {
    public var edges: [Edge: EdgeZone]
    public var corners: [Corner: CornerZone]
    /// The pages of buttons and controls on a dedicated trackpad; empty: the numpad.
    public var pages: [Grid]
    /// Letters drawn while Fn is held (`Glyphs`), by upper-case letter.
    public var glyphs: [String: Action] = [:]

    /// The first page.
    public var grid: Grid? {
        get { pages.first }
        set { pages = newValue.map { [$0] } ?? [] }
    }

    public init(edges: [Edge: EdgeZone] = [:], corners: [Corner: CornerZone] = [:], grid: Grid? = nil) {
        self.edges = edges
        self.corners = corners
        self.pages = grid.map { [$0] } ?? []
    }

    /// The pages to use on a dedicated trackpad.
    public var gridPages: [Grid] { pages.isEmpty ? [.numpad] : pages }

    public func zone(_ edge: Edge) -> EdgeZone { edges[edge] ?? .off }
    public func zone(_ corner: Corner) -> CornerZone { corners[corner] ?? .off }

    /// `other`'s zones replace these, zone by zone (a profile's `extends`).
    public func overlaid(with other: Layout) -> Layout {
        var layout = Layout(edges: edges.merging(other.edges) { $1 }, corners: corners.merging(other.corners) { $1 })
        layout.pages = other.pages.isEmpty ? pages : other.pages
        layout.glyphs = glyphs.merging(other.glyphs) { $1 }
        return layout
    }

    /// The recognizer settings this layout needs, on top of the tuning in `base`.
    public func recognizerConfig(base: EdgeRecognizerConfig) -> EdgeRecognizerConfig {
        var config = base
        config.edges = Set(Edge.allCases.filter { !zone($0).isOff })
        config.edgeHalves = [:]
        for edge in config.edges where zone(edge).isSplit {
            config.edgeHalves[edge] = Set(EdgeHalf.allCases.filter { !zone(edge)[$0].isOff })
        }
        config.corners = Set(Corner.allCases.filter { !zone($0).isOff })
        config.patternCorners = Set(Corner.allCases.filter { !zone($0).patterns.isEmpty })
        config.doubleTapCorners = Set(Corner.allCases.filter { zone($0).double != nil && !config.patternCorners.contains($0) })
        config.doubleOnlyCorners = config.doubleTapCorners.filter { zone($0).tap == nil }
        config.longPressCorners = Set(Corner.allCases.filter {
            (zone($0).long != nil || zone($0).hold != nil) && !config.patternCorners.contains($0)
        })
        return config
    }
}

extension Settings {
    /// The layout chosen in the Layout tab.
    public var layout: Layout {
        var layout = Layout()
        for edge in Edge.allCases {
            layout.edges[edge] = switch assignment(of: edge) {
            case .off: .off
            case .volume: .level(.volume)
            case .brightness: .level(.brightness)
            case .keyboardLight: .level(.keyboardLight)
            case .trackSwipe: .swipe(forward: .builtin(.nextTrack), backward: .builtin(.previousTrack), distanceMM: nil)
            case .clipboardHistory: .history(.clipboard)
            case .windowSwitcher: .history(.windows)
            }
        }
        for corner in Corner.allCases {
            layout.corners[corner] = switch assignment(of: corner) {
            case .off: .off
            case .mute: CornerZone(double: .builtin(.mute))
            case .playPause: CornerZone(double: .builtin(.playPause))
            }
        }
        return layout
    }
}

/// A jog wheel or relative slider along an edge: one step each `detentMM`, in either direction,
/// as often as the finger keeps moving.
public struct Stepper: Hashable, Sendable {
    public let detentMM: Double
    private var anchorMM: Double?

    public init(detentMM: Double) {
        self.detentMM = max(0.5, detentMM)
    }

    /// Feeds the finger's position along the edge; returns the steps taken since the last call
    /// (positive: forward).
    public mutating func move(toAlongMM along: Double) -> Int {
        guard let anchor = anchorMM else {
            anchorMM = along
            return 0
        }
        let steps = Int((along - anchor) / detentMM)
        if steps != 0 { anchorMM = anchor + Double(steps) * detentMM }
        return steps
    }

    public mutating func endGesture() { anchorMM = nil }
}

/// One part of a layout that a profile sets or leaves to what it builds on: an edge, a corner, a
/// letter, or the control desk's pages (one part: they are replaced as a whole).
public enum LayoutPart: Hashable, Sendable, Comparable {
    case edge(Edge)
    case corner(Corner)
    case glyph(String)
    case pages

    /// `edge.left`, `corner.topRight`, `glyph.S`, `pages`: for storing notices.
    public var key: String {
        switch self {
        case let .edge(edge): "edge.\(edge.rawValue)"
        case let .corner(corner): "corner.\(corner.rawValue)"
        case let .glyph(letter): "glyph.\(letter)"
        case .pages: "pages"
        }
    }

    public init?(key: String) {
        let parts = key.split(separator: ".", maxSplits: 1).map(String.init)
        switch (parts.first, parts.count) {
        case ("pages", 1): self = .pages
        case ("edge", 2): guard let edge = Edge(rawValue: parts[1]) else { return nil }; self = .edge(edge)
        case ("corner", 2): guard let corner = Corner(rawValue: parts[1]) else { return nil }; self = .corner(corner)
        case ("glyph", 2): self = .glyph(parts[1])
        default: return nil
        }
    }

    public static func < (a: LayoutPart, b: LayoutPart) -> Bool { a.key < b.key }
}

extension Layout {
    /// The parts this layout sets itself.
    public var parts: Set<LayoutPart> {
        var parts = Set(edges.keys.map(LayoutPart.edge)).union(corners.keys.map(LayoutPart.corner)).union(glyphs.keys.map(LayoutPart.glyph))
        if !pages.isEmpty { parts.insert(.pages) }
        return parts
    }

    /// Whether two layouts say the same about a part (both leaving it unset counts as the same).
    public func same(_ part: LayoutPart, as other: Layout) -> Bool {
        switch part {
        case let .edge(edge): edges[edge] == other.edges[edge]
        case let .corner(corner): corners[corner] == other.corners[corner]
        case let .glyph(letter): glyphs[letter] == other.glyphs[letter]
        case .pages: pages == other.pages
        }
    }

    /// The parts where this layout and `other` differ.
    public func changedParts(from other: Layout) -> Set<LayoutPart> {
        parts.union(other.parts).filter { !same($0, as: other) }
    }

    /// Removes a part, so it comes from what the layout builds on.
    public mutating func clear(_ part: LayoutPart) {
        switch part {
        case let .edge(edge): edges[edge] = nil
        case let .corner(corner): corners[corner] = nil
        case let .glyph(letter): glyphs[letter] = nil
        case .pages: pages = []
        }
    }

    /// Copies one part from `other` (unset there: unset here).
    public mutating func copy(_ part: LayoutPart, from other: Layout) {
        switch part {
        case let .edge(edge): edges[edge] = other.edges[edge]
        case let .corner(corner): corners[corner] = other.corners[corner]
        case let .glyph(letter): glyphs[letter] = other.glyphs[letter]
        case .pages: pages = other.pages
        }
    }

    /// What a layout has to set on top of `parent` to end up as `self` once resolved on `resolvedBase`
    /// (what `parent` itself builds on): the parts that differ. A part `parent` sets but `self`
    /// leaves to the base gets the base's value, so nothing changes; a letter or the pages can't be
    /// "unset" on top of a parent and are left to it.
    public func overlay(onto parent: Layout, resolvedBase: Layout) -> Layout {
        var overlay = Layout()
        for part in changedParts(from: parent) {
            if self.parts.contains(part) {
                overlay.copy(part, from: self)
            } else {
                switch part {
                case let .edge(edge): overlay.edges[edge] = resolvedBase.zone(edge)
                case let .corner(corner): overlay.corners[corner] = resolvedBase.zone(corner)
                case .glyph, .pages: break
                }
            }
        }
        return overlay
    }
}

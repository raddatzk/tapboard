/// What an edge does.
public enum EdgeAssignment: String, CaseIterable, Hashable, Sendable, Codable {
    case off, volume, brightness, keyboardLight, trackSwipe, clipboardHistory, windowSwitcher

    /// A slider over a system level (as opposed to a swipe).
    public var isLevel: Bool { self == .volume || self == .brightness || self == .keyboardLight }
}

/// What a double tap in a corner does.
public enum CornerAssignment: String, CaseIterable, Hashable, Sendable, Codable {
    case off, mute, playPause
}

/// The haptic strength setting, mapped onto the actuator's second argument (spike round 4, blind
/// check: 0.5 weaker, 0 and 1 the default, 2 and more stronger).
public enum HapticStrength: String, CaseIterable, Hashable, Sendable, Codable {
    case light, medium, strong

    public var actuatorArgument: Float {
        switch self {
        case .light: 0.5
        case .medium: 0
        case .strong: 2
        }
    }
}

/// Everything the person can change in Settings. Until profiles arrive (v0.2) this is the one layout.
/// Decoding is forgiving: a missing or unknown value falls back to its default, and numbers are
/// clamped to their range, so an old or hand-edited file never breaks tapboard.
public struct Settings: Hashable, Sendable {
    public var edges: [Edge: EdgeAssignment]
    public var corners: [Corner: CornerAssignment]
    public var hapticsEnabled: Bool
    public var hapticStrength: HapticStrength
    /// The HUD while a slider moves.
    public var showLevelHUD: Bool
    /// The HUD's confirmation of swipes and taps.
    public var showActionHUD: Bool
    /// Width of the edge strips.
    public var stripMM: Double
    /// Distance along the edge that covers a slider's whole range ("sensitivity").
    public var sliderSpanMM: Double
    /// Distance a swipe travels before it skips a track.
    public var swipeDistanceMM: Double
    /// Time between the first tap's lift and the second touch-down.
    public var doubleTapWindow: Double
    /// Trackpads (by multitouch id) used as a dedicated surface: no pointer, a grid of buttons.
    public var dedicatedTrackpads: Set<UInt64> = []
    /// A finger resting this long in a corner is a long press (or holds its key).
    public var longPressDuration: Double = EdgeRecognizerConfig().longPressDuration
    /// Side of a corner's square.
    public var cornerMM: Double = EdgeRecognizerConfig().cornerMM
    /// Edges and corners ignore a touch-down this soon after a key press (0: off). Not measured: the
    /// recorded typing was covered by the palm filter (CONCEPT.md "Touch recognition").
    public var typingGuard: Double = 0.3
    /// VoiceOver announces levels and actions (CONCEPT.md "Accessibility").
    public var announceChanges: Bool = false
    /// The profiles folder; nil: `~/Library/Application Support/tapboard/Profiles`.
    public var profilesFolder: String?
    /// The overlay with the buttons and controls while a finger is on a dedicated trackpad.
    public var showGridOverlay: Bool = true
    /// The standard layout as a profile in YAML (written by the app's trackpad editor). nil: the
    /// layout built from `edges` and `corners`, as saved before the editor existed.
    public var layoutYAML: String?
    /// Bundle identifiers of apps in which edges, corners and glyphs do nothing (games, remote desktops).
    public var excludedApps: [String] = []
    /// How many texts the clipboard history keeps (in memory only).
    public var clipboardHistoryLength: Int = 20
    /// A global key combination that pauses and resumes tapboard (profile form, e.g. `ctrl+opt+cmd+p`).
    public var pauseShortcut: String?
    /// Fetch the preset catalog from GitHub when the app starts, so presets change without a release.
    public var downloadPresets: Bool = true
    /// Presets switched on from the catalog, by id: they apply like profiles and follow updates.
    public var activePresets: [String] = []
    /// Presets held at one version, by id → that version's SHA-256.
    public var pinnedPresets: [String: String] = [:]

    /// The upper ends are wide on purpose: larger zones and longer timings are accessibility options.
    public static let ranges = (
        stripMM: 8.0...20.0,
        sliderSpanMM: 30.0...100.0,
        swipeDistanceMM: 5.0...20.0,
        doubleTapWindow: 0.15...0.6,
        longPressDuration: 0.3...1.5,
        cornerMM: 12.0...30.0,
        typingGuard: 0.0...1.0,
        clipboardHistoryLength: 5...100
    )

    /// The default layout (CONCEPT.md "Features") and the measured defaults ("Touch recognition").
    public static let standard = Settings(
        edges: [.right: .volume, .left: .brightness, .top: .keyboardLight, .bottom: .trackSwipe],
        corners: [.topRight: .mute, .bottomLeft: .playPause, .topLeft: .off, .bottomRight: .off],
        hapticsEnabled: true, hapticStrength: .medium, showLevelHUD: true, showActionHUD: true,
        stripMM: EdgeRecognizerConfig().stripMM, sliderSpanMM: 60, swipeDistanceMM: 10,
        doubleTapWindow: EdgeRecognizerConfig().doubleTapWindow
    )

    public init(edges: [Edge: EdgeAssignment], corners: [Corner: CornerAssignment], hapticsEnabled: Bool,
                hapticStrength: HapticStrength, showLevelHUD: Bool, showActionHUD: Bool, stripMM: Double,
                sliderSpanMM: Double, swipeDistanceMM: Double, doubleTapWindow: Double) {
        self.edges = edges
        self.corners = corners
        self.hapticsEnabled = hapticsEnabled
        self.hapticStrength = hapticStrength
        self.showLevelHUD = showLevelHUD
        self.showActionHUD = showActionHUD
        self.stripMM = stripMM
        self.sliderSpanMM = sliderSpanMM
        self.swipeDistanceMM = swipeDistanceMM
        self.doubleTapWindow = doubleTapWindow
    }

    public func assignment(of edge: Edge) -> EdgeAssignment { edges[edge] ?? .off }
    public func assignment(of corner: Corner) -> CornerAssignment { corners[corner] ?? .off }

    /// The recognizer watches only edges and corners that do something.
    public var recognizerConfig: EdgeRecognizerConfig {
        var config = EdgeRecognizerConfig()
        config.edges = Set(Edge.allCases.filter { assignment(of: $0) != .off })
        config.corners = Set(Corner.allCases.filter { assignment(of: $0) != .off })
        config.stripMM = stripMM
        config.doubleTapWindow = doubleTapWindow
        config.longPressDuration = longPressDuration
        config.cornerMM = cornerMM
        return config
    }

    /// Every number within its range.
    public var clamped: Settings {
        var s = self
        s.stripMM = Self.clamp(stripMM, Self.ranges.stripMM, Self.standard.stripMM)
        s.sliderSpanMM = Self.clamp(sliderSpanMM, Self.ranges.sliderSpanMM, Self.standard.sliderSpanMM)
        s.swipeDistanceMM = Self.clamp(swipeDistanceMM, Self.ranges.swipeDistanceMM, Self.standard.swipeDistanceMM)
        s.doubleTapWindow = Self.clamp(doubleTapWindow, Self.ranges.doubleTapWindow, Self.standard.doubleTapWindow)
        s.longPressDuration = Self.clamp(longPressDuration, Self.ranges.longPressDuration, Self.standard.longPressDuration)
        s.cornerMM = Self.clamp(cornerMM, Self.ranges.cornerMM, Self.standard.cornerMM)
        s.typingGuard = Self.clamp(typingGuard, Self.ranges.typingGuard, Self.standard.typingGuard)
        s.clipboardHistoryLength = min(max(clipboardHistoryLength, Self.ranges.clipboardHistoryLength.lowerBound),
                                       Self.ranges.clipboardHistoryLength.upperBound)
        return s
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}

extension Settings: Codable {
    private enum CodingKeys: String, CodingKey {
        case edges, corners, hapticsEnabled, hapticStrength, showLevelHUD, showActionHUD,
             stripMM, sliderSpanMM, swipeDistanceMM, doubleTapWindow, dedicatedTrackpads,
             longPressDuration, cornerMM, typingGuard, announceChanges, profilesFolder, showGridOverlay,
             layoutYAML, excludedApps, clipboardHistoryLength, pauseShortcut, downloadPresets, activePresets, pinnedPresets
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings.standard
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        // Per entry, so one unknown value only resets that edge or corner.
        func entries<K: Hashable & Decodable & CodingKeyRepresentable, V: RawRepresentable<String>>(_ key: CodingKeys, _ fallback: [K: V]) -> [K: V] {
            guard let raw = (try? c.decodeIfPresent([K: String].self, forKey: key)) ?? nil else { return fallback }
            return fallback.merging(raw.compactMapValues(V.init(rawValue:))) { $1 }
        }
        var settings = Settings(
            edges: entries(.edges, d.edges), corners: entries(.corners, d.corners),
            hapticsEnabled: value(.hapticsEnabled, d.hapticsEnabled),
            hapticStrength: value(.hapticStrength, d.hapticStrength),
            showLevelHUD: value(.showLevelHUD, d.showLevelHUD), showActionHUD: value(.showActionHUD, d.showActionHUD),
            stripMM: value(.stripMM, d.stripMM), sliderSpanMM: value(.sliderSpanMM, d.sliderSpanMM),
            swipeDistanceMM: value(.swipeDistanceMM, d.swipeDistanceMM),
            doubleTapWindow: value(.doubleTapWindow, d.doubleTapWindow)
        )
        // As strings: the ids exceed what JSON numbers hold exactly.
        settings.dedicatedTrackpads = Set(value(.dedicatedTrackpads, [String]()).compactMap(UInt64.init))
        settings.longPressDuration = value(.longPressDuration, d.longPressDuration)
        settings.cornerMM = value(.cornerMM, d.cornerMM)
        settings.typingGuard = value(.typingGuard, d.typingGuard)
        settings.announceChanges = value(.announceChanges, d.announceChanges)
        settings.showGridOverlay = value(.showGridOverlay, d.showGridOverlay)
        settings.profilesFolder = (try? c.decodeIfPresent(String.self, forKey: .profilesFolder)) ?? nil
        settings.layoutYAML = (try? c.decodeIfPresent(String.self, forKey: .layoutYAML)) ?? nil
        settings.excludedApps = value(.excludedApps, [String]())
        settings.clipboardHistoryLength = value(.clipboardHistoryLength, d.clipboardHistoryLength)
        settings.pauseShortcut = (try? c.decodeIfPresent(String.self, forKey: .pauseShortcut)) ?? nil
        settings.downloadPresets = value(.downloadPresets, d.downloadPresets)
        settings.activePresets = value(.activePresets, d.activePresets)
        settings.pinnedPresets = value(.pinnedPresets, d.pinnedPresets)
        self = settings.clamped
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(edges.mapValues(\.rawValue), forKey: .edges)
        try c.encode(corners.mapValues(\.rawValue), forKey: .corners)
        try c.encode(hapticsEnabled, forKey: .hapticsEnabled)
        try c.encode(hapticStrength, forKey: .hapticStrength)
        try c.encode(showLevelHUD, forKey: .showLevelHUD)
        try c.encode(showActionHUD, forKey: .showActionHUD)
        try c.encode(stripMM, forKey: .stripMM)
        try c.encode(sliderSpanMM, forKey: .sliderSpanMM)
        try c.encode(swipeDistanceMM, forKey: .swipeDistanceMM)
        try c.encode(doubleTapWindow, forKey: .doubleTapWindow)
        try c.encode(dedicatedTrackpads.sorted().map(String.init), forKey: .dedicatedTrackpads)
        try c.encode(longPressDuration, forKey: .longPressDuration)
        try c.encode(cornerMM, forKey: .cornerMM)
        try c.encode(typingGuard, forKey: .typingGuard)
        try c.encode(announceChanges, forKey: .announceChanges)
        try c.encode(showGridOverlay, forKey: .showGridOverlay)
        try c.encodeIfPresent(profilesFolder, forKey: .profilesFolder)
        try c.encodeIfPresent(layoutYAML, forKey: .layoutYAML)
        try c.encode(excludedApps, forKey: .excludedApps)
        try c.encode(clipboardHistoryLength, forKey: .clipboardHistoryLength)
        try c.encodeIfPresent(pauseShortcut, forKey: .pauseShortcut)
        try c.encode(downloadPresets, forKey: .downloadPresets)
        try c.encode(activePresets, forKey: .activePresets)
        try c.encode(pinnedPresets, forKey: .pinnedPresets)
    }
}

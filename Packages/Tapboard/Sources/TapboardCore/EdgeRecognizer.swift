/// Tunables, defaults from the spike traces (docs/CONCEPT.md "Touch recognition").
public struct EdgeRecognizerConfig: Hashable, Sendable {
    /// Width of each edge strip. A touch can only become a slider if it touches down inside one.
    public var stripMM: Double = 12
    /// Wider contacts are palms.
    public var maxFingerWidthMM: Double = 10
    /// Contacts that land lightly and longer than this are grazing palms (spike round 6: light
    /// fingertips at the edge land ≤ 8.6 mm long, grazing palms ≥ 10.0 mm).
    public var maxLightLandingMM: Double = 9.5
    /// A second finger arrives 0–24 ms after the first in a scroll; never claim before this.
    public var multiFingerWindow: Double = 0.030
    /// Movement along the edge that turns a held touch into a slider (reached in 50–100 ms).
    public var claimAlongMM: Double = 3
    /// Movement away from the edge that releases the hold (a pointer move starting at the edge).
    public var releaseAwayMM: Double = 3
    /// A move straight away from the edge is released sooner: after this distance, if it went at
    /// least `quickReleaseRatio` times as far away as along, and the contact stopped widening
    /// `quickReleaseSettle` ago. Shortens the hold of a pointer move that starts in a strip
    /// (spike: 87–214 ms at 3 mm). Not measured yet; the cursor catches up on release anyway.
    public var quickReleaseAwayMM: Double = 2
    public var quickReleaseRatio: Double = 3
    public var quickReleaseSettle: Double = 0.024
    public var edges: Set<Edge> = Set(Edge.allCases)
    /// For split edges: the halves in use. A touch that starts in the other half passes through.
    public var edgeHalves: [Edge: Set<EdgeHalf>] = [:]
    /// Corners that take taps.
    public var corners: Set<Corner> = Set(Corner.allCases)
    /// Corners with a double-tap action: a single tap there is reported only once the double-tap
    /// window has passed (`expireTaps`); elsewhere at once.
    public var doubleTapCorners: Set<Corner> = Set(Corner.allCases)
    /// Corners with a long-press action.
    public var longPressCorners: Set<Corner> = []
    /// A resting finger in a corner becomes a long press after this long …
    public var longPressDuration: Double = 0.5
    /// … if it moved less than this.
    public var maxLongPressMoveMM: Double = 3
    /// Side of a corner's square. Wider than the strips: the recorded corner taps landed up to
    /// 12.4 mm from one edge and 18.3 mm from the other (spike trace corner-double-tap).
    public var cornerMM: Double = 20
    /// A tap lifts within this time. The spike recorded 32–64 ms, but deliberate corner taps in use
    /// (watching a film, 19 Dec 2026) rested 98–317 ms and were missed at 200 ms.
    public var maxTapDuration: Double = 0.35
    /// … and moves less than this (recorded: ≤ 1 mm).
    public var maxTapMoveMM: Double = 2
    /// The second tap of a double tap touches down this soon after the first lifted (recorded: 92–140 ms;
    /// pairs were > 500 ms apart).
    public var doubleTapWindow: Double = 0.25
    /// Corners with a double tap and no single tap: nothing waits on their window, so the second
    /// tap may come as late as `doubleOnlyWindow`. Deliberate clicks there came 0.8–1.0 s apart
    /// (field log, 19 Dec 2026).
    public var doubleOnlyCorners: Set<Corner> = []
    public var doubleOnlyWindow: Double = 1.0
    /// Corners with tap rhythms (CONCEPT.md "Corners, taps and patterns"): every touch there is a
    /// short (`.`) or long (`-`) tap, and the sequence is reported once it pauses (`.pattern`).
    public var patternCorners: Set<Corner> = []
    /// A long tap in a rhythm rests up to this long (a short one up to `maxTapDuration`).
    public var maxLongTapDuration: Double = 0.8
    /// A rhythm ends after this pause. Not measured yet.
    public var patternGap: Double = 0.4

    public init() {}
}

/// What the recognizer decided. The app turns these into cursor holds, dropped events and actions.
public enum EdgeEvent: Hashable, Sendable {
    /// A single finger touched down in a strip: hold the cursor where it is, but let clicks through.
    case hold
    /// The held touch moved along an edge: it is a slider now; drop its events.
    case claim(Edge)
    /// The slider's finger moved; `alongMM` is its position along the edge.
    case slide(Edge, alongMM: Double)
    /// The touch will not become a slider: stop holding the cursor.
    case release(ReleaseReason)
    /// The slider's finger lifted, or a second finger joined.
    case end(Edge)
    /// The held touch started in a corner and may be a tap: its clicks (tap to click) belong to
    /// tapboard until shortly after it lifts. Follows `.hold`.
    case cornerTouch(Corner)
    /// The second of two quick taps in a corner lifted.
    case doubleTap(Corner)
    /// A single tap in a corner: at its lift, or, in a corner with a double tap, once the double-tap
    /// window has passed without a second tap (see `expireTaps`).
    case tap(Corner)
    /// A finger rests in a corner (`longPressCorners` only); `longPressEnded` follows at its lift.
    case longPress(Corner)
    case longPressEnded(Corner)
    /// A tap rhythm in a corner ended: `.` for a short tap, `-` for a long one, e.g. `..-`.
    case pattern(Corner, String)
}

public enum ReleaseReason: Hashable, Sendable {
    case lifted, movedAway, secondFinger, palm, click
    /// A corner touch that rested too long to be a tap, outside any strip.
    case rested
}

/// "Hold early, decide late" (spike rounds 3–5): a single finger that touches down in an edge strip
/// holds the cursor right away, so it never visibly moves; it becomes a slider only after moving
/// along the edge, and only if no button went down. Clicks, drags and pointer moves that start at
/// the edge pass through. Pure state machine over frames, so it is tested with recorded traces.
public struct EdgeRecognizer: Sendable {
    public let surface: Surface
    public let config: EdgeRecognizerConfig
    private var palmFilter: PalmFilter
    private var phase: Phase = .idle
    /// The half of the edge the last claimed touch started in, however far it slid since.
    public private(set) var claimedHalf: EdgeHalf = .lower
    /// The last tap: its corner and when it lifted, waiting for a second one.
    private var lastTap: (corner: Corner, liftedAt: Double)?
    /// A rhythm in progress: its corner, the taps so far and when the last one lifted.
    private var rhythm: (corner: Corner, symbols: String, liftedAt: Double)?

    private enum Phase: Sendable {
        case idle
        /// Holding the cursor, not yet decided.
        case pending(Pending)
        case claimed(id: Int32, edge: Edge)
        case longPressing(id: Int32, corner: Corner)
        /// A finger rests in a corner: every physical click counts as a tap there (`cornerClicked`).
        case cornerResting(id: Int32, corner: Corner, origin: Point)
        /// Decided against a slider; wait until every finger has lifted.
        case ignoring
    }

    private struct Pending: Sendable {
        let id: Int32
        let origin: Point
        let start: Double
        /// The corner it touched down in.
        let corner: Corner?
        /// Where the contact was when it last got wider: movement away from the edge is measured
        /// from there (see `process`).
        var landing: Point
        var landedAt: Double
        var width: Double
        /// Edges it may still become a slider on.
        var candidates: Set<Edge>
        /// The corner it may still be a tap in.
        var tapCorner: Corner?
    }

    public init(surface: Surface, config: EdgeRecognizerConfig = EdgeRecognizerConfig()) {
        self.surface = surface
        self.config = config
        self.palmFilter = PalmFilter(maxFingerWidthMM: config.maxFingerWidthMM, maxLightLandingMM: config.maxLightLandingMM)
    }

    public var isHolding: Bool {
        switch phase {
        case .pending, .claimed, .longPressing, .cornerResting: true
        case .idle, .ignoring: false
        }
    }

    public var claimedEdge: Edge? {
        if case let .claimed(_, edge) = phase { return edge }
        return nil
    }

    /// Drops the touch that is being held, e.g. because it came right after a key press (the typing
    /// guard). It is ignored until every finger has lifted.
    public mutating func ignoreTouch() {
        if case .pending = phase { phase = .ignoring }
    }

    /// A physical click while a finger rests in a corner (its clicks are tapboard's, see
    /// `InputGate.suppressClicks`): counts as a tap there, so a finger can stay on the pad and click
    /// twice for a double tap (field report, 19 Dec 2026). The touch's own lift then is no tap, so a
    /// tap-to-click click that arrives before the lift is counted once.
    public mutating func cornerClicked(at time: Double) -> [EdgeEvent] {
        let corner: Corner
        switch phase {
        case let .pending(pending):
            guard let c = pending.corner, !config.patternCorners.contains(c) else { return [] }
            corner = c
            phase = .cornerResting(id: pending.id, corner: c, origin: pending.origin)
        case let .cornerResting(_, c, _):
            corner = c
        default:
            return []
        }
        if let last = lastTap, last.corner == corner {
            lastTap = nil
            return [.doubleTap(corner)]
        }
        let earlier = flushTap()
        guard config.doubleTapCorners.contains(corner) else { return earlier + [.tap(corner)] }
        lastTap = (corner, time)
        return earlier
    }

    /// A mouse button went down. A held touch is a click from now on and never becomes a slider.
    public mutating func buttonPressed() -> [EdgeEvent] {
        guard case .pending = phase else { return [] }
        phase = .ignoring
        return [.release(.click)]
    }

    public mutating func process(_ frame: TouchFrame) -> [EdgeEvent] {
        let fingers = palmFilter.fingers(in: frame)

        switch phase {
        case .idle:
            guard let finger = fingers.first else { return [] }
            let single = fingers.count == 1
            let corner = single ? corner(containing: finger.position) : nil
            // A corner with an action is the corner's alone: a touch that starts there never becomes
            // an edge slider, as the trackpad drawing shows (field log 19 Dec 2026: a tap meant for
            // play/pause bottom left became the left edge's clipboard slider). An empty corner
            // leaves its square to the edges.
            let candidates = single && corner == nil ? strips(containing: finger.position) : []
            var events: [EdgeEvent] = []
            if let last = lastTap, last.corner != corner || frame.timestamp - last.liftedAt > window(last.corner) {
                events += flushTap()
            }
            if let current = rhythm, current.corner != corner || frame.timestamp - current.liftedAt > config.patternGap {
                events += flushRhythm()
            }
            if candidates.isEmpty && corner == nil {
                phase = .ignoring // the origin rule: a touch that starts elsewhere never claims
                return events
            }
            phase = .pending(Pending(id: finger.id, origin: finger.position, start: frame.timestamp, corner: corner,
                                     landing: finger.position, landedAt: frame.timestamp, width: finger.minorAxisMM,
                                     candidates: candidates, tapCorner: corner))
            return events + (corner.map { [.hold, .cornerTouch($0)] } ?? [.hold])

        case var .pending(pending):
            let id = pending.id, origin = pending.origin
            guard let finger = fingers.first(where: { $0.id == id }) else {
                phase = fingers.isEmpty ? .idle : .ignoring
                if palmFilter.isPalm(id) { return [.release(.palm)] }
                return [.release(.lifted)] + tapEnded(pending, at: frame.timestamp)
            }
            if fingers.count > 1 {
                phase = .ignoring
                return flushTap() + [.release(.secondFinger)]
            }
            let elapsed = frame.timestamp - pending.start
            let moved = surface.distanceMM(from: origin, to: finger.position)
            var events: [EdgeEvent] = []
            if let tapCorner = pending.tapCorner, elapsed > maxDuration(tapCorner) || moved > config.maxTapMoveMM {
                pending.tapCorner = nil
                events += flushTap() + flushRhythm()
            }
            let mayLongPress = pending.corner.map { config.longPressCorners.contains($0) } == true
                && moved <= config.maxLongPressMoveMM
            if mayLongPress, elapsed >= config.longPressDuration, let corner = pending.corner {
                phase = .longPressing(id: id, corner: corner)
                return events + flushTap() + [.longPress(corner)]
            }
            // A fingertip that lands right at the edge is partly off the sensor: its contact is narrow
            // and its centre moves inwards while it settles (log of 19 Dec 2026: 3.7–4.6 mm wide at
            // 0 mm from the edge). That is not a move away from the edge, so while the contact keeps
            // getting wider, "away" is measured from its latest position.
            if finger.minorAxisMM > pending.width {
                pending.width = finger.minorAxisMM
                pending.landing = finger.position
                pending.landedAt = frame.timestamp
            }
            let settled = frame.timestamp - pending.landedAt >= config.quickReleaseSettle
            for edge in pending.candidates {
                let away = surface.awayMM(from: pending.landing, to: finger.position, edge: edge)
                let along = surface.movedAlongMM(from: origin, to: finger.position, edge: edge)
                let straightAway = settled && away >= config.quickReleaseAwayMM && away >= along * config.quickReleaseRatio
                if (away >= config.releaseAwayMM && away > along) || straightAway { pending.candidates.remove(edge) }
            }
            let remaining = pending.candidates
            if remaining.isEmpty && pending.tapCorner == nil && !mayLongPress {
                // A finger resting in a corner stays the corner's: it may still click.
                if let corner = pending.corner, moved <= config.maxTapMoveMM, !config.patternCorners.contains(corner) {
                    phase = .cornerResting(id: id, corner: corner, origin: origin)
                    return events
                }
                phase = .ignoring
                return events + [.release(moved > config.maxTapMoveMM ? .movedAway : .rested)]
            }
            let best = remaining
                .map { ($0, surface.movedAlongMM(from: origin, to: finger.position, edge: $0)) }
                .filter { $0.1 >= config.claimAlongMM }
                .max { $0.1 < $1.1 }
            if elapsed >= config.multiFingerWindow, let (edge, _) = best {
                phase = .claimed(id: id, edge: edge)
                claimedHalf = surface.half(origin, on: edge)
                return events + flushTap() + [.claim(edge), .slide(edge, alongMM: surface.alongMM(finger.position, on: edge))]
            }
            phase = .pending(pending)
            return events

        case let .longPressing(id, corner):
            guard fingers.count == 1, fingers.first?.id == id else {
                phase = fingers.isEmpty ? .idle : .ignoring
                return [.longPressEnded(corner), .release(fingers.isEmpty ? .lifted : .secondFinger)]
            }
            return []

        case let .cornerResting(id, _, origin):
            guard let finger = fingers.first(where: { $0.id == id }) else {
                phase = fingers.isEmpty ? .idle : .ignoring
                return [.release(.lifted)]
            }
            if fingers.count > 1 {
                phase = .ignoring
                return [.release(.secondFinger)]
            }
            if surface.distanceMM(from: origin, to: finger.position) > config.maxLongPressMoveMM {
                phase = .ignoring
                return [.release(.movedAway)]
            }
            return []

        case let .claimed(id, edge):
            guard fingers.count == 1, let finger = fingers.first, finger.id == id else {
                phase = fingers.isEmpty ? .idle : .ignoring
                return [.end(edge)]
            }
            return [.slide(edge, alongMM: surface.alongMM(finger.position, on: edge))]

        case .ignoring:
            if fingers.isEmpty { phase = .idle }
            return []
        }
    }

    /// Reports a single tap still waiting for a second one, once the double-tap window has passed,
    /// and a rhythm once it paused. Call it from a timer after a tap lifted: no frames arrive while
    /// nothing touches the pad.
    public mutating func expireTaps(at time: Double) -> [EdgeEvent] {
        var events: [EdgeEvent] = []
        // Not while the second tap is under way: it touched down in time, and a slow one may still
        // be resting when the window runs out (field log, 19 Dec 2026).
        if let last = lastTap, time - last.liftedAt > window(last.corner), !isSecondTap(in: last.corner) { events += flushTap() }
        if let current = rhythm, time - current.liftedAt > config.patternGap, !isHolding { events += flushRhythm() }
        return events
    }

    private func window(_ corner: Corner) -> Double {
        config.doubleOnlyCorners.contains(corner) ? max(config.doubleTapWindow, config.doubleOnlyWindow) : config.doubleTapWindow
    }

    private func isSecondTap(in corner: Corner) -> Bool {
        if case let .pending(pending) = phase { return pending.tapCorner == corner }
        return false
    }

    /// Whether a single tap or a rhythm is waiting for its window.
    public var hasPendingTap: Bool { lastTap != nil || rhythm != nil }

    private func maxDuration(_ corner: Corner) -> Double {
        config.patternCorners.contains(corner) ? config.maxLongTapDuration : config.maxTapDuration
    }

    private mutating func flushRhythm() -> [EdgeEvent] {
        guard let current = rhythm else { return [] }
        rhythm = nil
        return [.pattern(current.corner, current.symbols)]
    }

    private mutating func flushTap() -> [EdgeEvent] {
        guard let last = lastTap else { return [] }
        lastTap = nil
        return [.tap(last.corner)]
    }

    /// A held touch lifted: if it was a tap, report it, remember it or complete a double tap.
    private mutating func tapEnded(_ pending: Pending, at time: Double) -> [EdgeEvent] {
        if let corner = pending.tapCorner, config.patternCorners.contains(corner) {
            let duration = time - pending.start
            guard duration <= config.maxLongTapDuration + 0.01 else { return flushRhythm() }
            let symbol = duration <= config.maxTapDuration + 0.01 ? "." : "-"
            let symbols = (rhythm?.corner == corner ? rhythm?.symbols ?? "" : "") + symbol
            let earlier = rhythm?.corner == corner ? [] : flushRhythm()
            rhythm = (corner, symbols, time)
            return flushTap() + earlier
        }
        guard let corner = pending.tapCorner, time - pending.start <= config.maxTapDuration + 0.01 else {
            return flushTap()
        }
        if let last = lastTap, last.corner == corner {
            lastTap = nil
            return [.doubleTap(corner)]
        }
        let earlier = flushTap()
        guard config.doubleTapCorners.contains(corner) else { return earlier + [.tap(corner)] }
        lastTap = (corner, time)
        return earlier
    }

    private func corner(containing p: Point) -> Corner? {
        config.corners.first { surface.isInCorner(p, $0, sizeMM: config.cornerMM) }
    }

    private func strips(containing p: Point) -> Set<Edge> {
        Set(config.edges.filter {
            surface.distanceMM(p, from: $0) <= config.stripMM && config.edgeHalves[$0]?.contains(surface.half(p, on: $0)) != false
        })
    }
}

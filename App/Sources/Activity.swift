import Foundation
import TapboardCore

/// An edge or a corner of the shared trackpad.
enum ZoneID: Hashable, Identifiable {
    case edge(Edge)
    case corner(Corner)
    var id: Self { self }

    var title: String {
        switch self {
        case let .edge(edge): edge.title
        case let .corner(corner): String(localized: "\(corner.title) corner")
        }
    }
}

/// The zone that fired last; a new id each time, so the same zone can flash twice.
struct ZoneFire: Equatable {
    let zone: ZoneID
    let id = UUID()
}

/// One decision tapboard took, in words (docs/UX.md "Activity timeline"). Kept in memory only, the
/// last 100, and never with touch coordinates.
struct Activity: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A slider, stepper, swipe, MIDI or history gesture ended.
        case edge(Edge, summary: String)
        /// A corner gesture ran an action.
        case corner(Corner, gesture: CornerGesture, action: String)
        /// A touch at an edge or in a corner was ignored because a key was just pressed.
        case typingGuard(sinceKey: Double)
        /// A touch that started in a strip was let go, and why.
        case released(ReleaseReason)
        case letter(String?)
        /// Drawn but under the threshold: the closest letter of the layout and its score.
        case letterMissed(closest: String?, score: Double)
        case grid(String)
        case profile(String?, app: String?)
        case excluded(app: String)
    }

    enum CornerGesture: String, Hashable {
        case tap, double, long, hold, rhythm

        var marker: String {
            switch self {
            case .tap: "●"
            case .double: "●●"
            case .long: "▬"
            case .hold: "⇩"
            case .rhythm: "♪"
            }
        }

        var name: String {
            switch self {
            case .tap: "tap"
            case .double: String(localized: "double tap")
            case .long: String(localized: "long press")
            case .hold: String(localized: "held key")
            case .rhythm: "rhythm"
            }
        }
    }

    let id = UUID()
    let date: Date
    let kind: Kind

    var zone: ZoneID? {
        switch kind {
        case let .edge(edge, _): .edge(edge)
        case let .corner(corner, _, _): .corner(corner)
        default: nil
        }
    }

    /// Touches that were let go: frequent and usually right, hidden unless asked for.
    var isMinor: Bool { if case .released = kind { true } else { false } }

    var symbol: String {
        switch kind {
        case .edge: "slider.horizontal.below.rectangle"
        case .corner: "square.dashed.inset.filled"
        case .typingGuard: "keyboard"
        case .released(.palm): "hand.raised"
        case .released: "arrow.up.and.down.and.arrow.left.and.right"
        case .letter, .letterMissed: "scribble"
        case .grid: "square.grid.3x3"
        case .profile: "square.stack.3d.up"
        case .excluded: "nosign"
        }
    }

    var title: String {
        switch kind {
        case let .edge(edge, summary): "\(edge.title): \(summary)"
        case let .corner(corner, gesture, action): String(localized: "\(corner.title) corner, \(gesture.name): \(action)")
        case let .typingGuard(since): String(format: String(localized: "Touch ignored: a key was pressed %.0f ms before"), since * 1000)
        case .released(.movedAway): String(localized: "Edge touch moved away from the edge: pointer, not a slider")
        case .released(.secondFinger): String(localized: "A second finger joined: normal gestures")
        case .released(.palm): String(localized: "Palm ignored")
        case .released(.click): String(localized: "Edge touch clicked: a click, not a slider")
        case .released(.rested): String(localized: "Corner touch rested too long for a tap")
        case .released(.lifted): String(localized: "Edge touch lifted without sliding")
        case let .letter(letter): letter.map { String(localized: "Letter \($0) drawn") } ?? String(localized: "Letter not recognized")
        case let .letterMissed(closest, score):
            closest.map { String(localized: "Letter not recognized: closest \($0) at \(Int(score * 100)) %, needs 78 %") } ?? String(localized: "Letter not recognized")
        case let .grid(action): String(localized: "Second trackpad: \(action)")
        case let .profile(name, app): String(localized: "Profile: \(name ?? "Standard")") + (app.map { String(localized: " (\($0) in front)") } ?? "")
        case let .excluded(app): String(localized: "Off while \(app) is in front")
        }
    }

    /// What the person can do if this was not what they meant: an explanation and, where a setting
    /// decided it, a change to try.
    func suggestion(settings: Settings, layout: Layout) -> Suggestion? {
        switch kind {
        case let .edge(edge, _):
            let narrower = max(Settings.ranges.stripMM.lowerBound, settings.stripMM - 2)
            return Suggestion(
                text: String(localized: "If this edge started by accident, start pointer moves a little further from the edge, or make the edges narrower."),
                change: narrower < settings.stripMM ? .stripMM(narrower) : nil, zone: .edge(edge))
        case let .corner(corner, gesture, _):
            switch gesture {
            case .tap:
                return Suggestion(
                    text: String(localized: "A single tap in a corner is easy to hit by accident. A double tap is safer: move the action there."),
                    change: layout.zone(corner).double == nil ? .tapToDouble(corner) : nil, zone: .corner(corner))
            case .double:
                let shorter = max(Settings.ranges.doubleTapWindow.lowerBound, settings.doubleTapWindow - 0.05)
                return Suggestion(text: String(localized: "Two separate taps counted as a double tap. A shorter double-tap window keeps them apart."),
                                  change: shorter < settings.doubleTapWindow ? .doubleTapWindow(shorter) : nil, zone: .corner(corner))
            case .long, .hold:
                let longer = min(Settings.ranges.longPressDuration.upperBound, settings.longPressDuration + 0.2)
                return Suggestion(text: String(localized: "A resting finger counted as a long press. A longer long press needs a more deliberate rest."),
                                  change: longer > settings.longPressDuration ? .longPress(longer) : nil, zone: .corner(corner))
            case .rhythm:
                return Suggestion(text: String(localized: "Rhythms count every tap in the corner; a pause of 400 ms ends one."), change: nil, zone: .corner(corner))
            }
        case .typingGuard:
            let shorter = max(0, settings.typingGuard - 0.1)
            return Suggestion(text: String(localized: "You meant this touch: the typing guard was too long for you."),
                              change: .typingGuard(shorter), zone: nil)
        case .released(.movedAway):
            let wider = min(Settings.ranges.stripMM.upperBound, settings.stripMM + 2)
            return Suggestion(text: String(localized: "To slide, move along the edge first; a move towards the middle is a pointer move. Wider edges catch slides that start further in."),
                              change: wider > settings.stripMM ? .stripMM(wider) : nil, zone: nil)
        case .released(.palm):
            return Suggestion(text: String(localized: "Wide contacts count as a palm, and so do large ones that barely touch. Use a fingertip, not the flat finger."), change: nil, zone: nil)
        case .letter(nil), .letterMissed:
            return Suggestion(text: String(localized: "Draw the letter in one stroke, large, as a capital, while holding Fn. Only the letters in the layout are tried."),
                              change: nil, zone: nil)
        default:
            return nil
        }
    }
}

struct Suggestion: Hashable {
    enum Change: Hashable {
        case stripMM(Double)
        case doubleTapWindow(Double)
        case longPress(Double)
        case typingGuard(Double)
        case tapToDouble(Corner)

        var title: String {
            switch self {
            case let .stripMM(mm): String(format: String(localized: "Edges %.0f mm wide"), mm)
            case let .doubleTapWindow(s): String(format: String(localized: "Double-tap window %.0f ms"), s * 1000)
            case let .longPress(s): String(format: String(localized: "Long press %.0f ms"), s * 1000)
            case let .typingGuard(s): s == 0 ? String(localized: "Typing guard off") : String(format: String(localized: "Typing guard %.0f ms"), s * 1000)
            case .tapToDouble: String(localized: "Move the tap to a double tap")
            }
        }
    }

    let text: String
    let change: Change?
    let zone: ZoneID?
}

extension EdgeEngine {
    /// Applies a suggested change. Moving a tap to a double tap changes the standard layout, or the
    /// active profile if the corner is set there.
    func apply(_ change: Suggestion.Change) {
        switch change {
        case let .stripMM(mm): settings.stripMM = mm
        case let .doubleTapWindow(s): settings.doubleTapWindow = s
        case let .longPress(s): settings.longPressDuration = s
        case let .typingGuard(s): settings.typingGuard = s
        case let .tapToDouble(corner):
            if var profile = activeProfile, var zone = profile.layout.corners[corner], let tap = zone.tap {
                zone.double = tap
                zone.tap = nil
                profile.layout.corners[corner] = zone
                try? profiles.save(profile)
            } else {
                var base = baseLayout
                var zone = base.zone(corner)
                guard let tap = zone.tap else { return }
                zone.double = tap
                zone.tap = nil
                base.corners[corner] = zone
                setBaseLayout(base)
            }
        }
    }
}

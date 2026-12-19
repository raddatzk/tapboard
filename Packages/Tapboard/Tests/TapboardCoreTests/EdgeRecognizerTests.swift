import Testing
import TapboardCore

/// The recognizer's rules on synthetic frames.
@Suite("EdgeRecognizer rules")
struct EdgeRecognizerTests {
    let surface = Surface(widthMM: 156, heightMM: 96)

    func frame(_ t: Double, _ touches: [Touch]) -> TouchFrame {
        TouchFrame(timestamp: t, deviceID: 1, touches: touches)
    }

    func finger(_ id: Int32 = 1, x: Double, y: Double, width: Double = 8) -> Touch {
        Touch(id: id, state: .touching, position: Point(x: x, y: y), majorAxisMM: 9, minorAxisMM: width)
    }

    /// x for a point `mm` from the right edge.
    func fromRight(_ mm: Double) -> Double { 1 - mm / surface.widthMM }

    @Test("A slide along the right edge holds, then claims after 3 mm and 30 ms")
    func claimAfterMovement() {
        var r = EdgeRecognizer(surface: surface)
        #expect(r.process(frame(0, [finger(x: fromRight(5), y: 0.5)])) == [.hold])
        // 2 mm along: still undecided
        #expect(r.process(frame(0.040, [finger(x: fromRight(5), y: 0.5 + 2 / 96)])) == [])
        let events = r.process(frame(0.048, [finger(x: fromRight(5), y: 0.5 + 4 / 96)]))
        #expect(events.first == .claim(.right))
        #expect(r.claimedEdge == .right)
        #expect(r.process(frame(0.1, [])) == [.end(.right)])
        #expect(!r.isHolding)
    }

    @Test("No claim inside the multi-finger window, however far it moved")
    func multiFingerWindow() {
        var r = EdgeRecognizer(surface: surface)
        _ = r.process(frame(0, [finger(x: fromRight(5), y: 0.5)]))
        #expect(r.process(frame(0.016, [finger(x: fromRight(5), y: 0.6)])) == [])
        #expect(r.process(frame(0.032, [finger(x: fromRight(5), y: 0.62)])).first == .claim(.right))
    }

    @Test("A second finger releases the hold and nothing claims until all lift")
    func secondFinger() {
        var r = EdgeRecognizer(surface: surface)
        _ = r.process(frame(0, [finger(x: fromRight(5), y: 0.5)]))
        #expect(r.process(frame(0.008, [finger(x: fromRight(5), y: 0.5), finger(2, x: 0.7, y: 0.5)])) == [.release(.secondFinger)])
        #expect(r.process(frame(0.1, [finger(x: fromRight(5), y: 0.8)])) == [])
        #expect(r.process(frame(0.2, [])) == [])
        #expect(r.process(frame(0.3, [finger(3, x: fromRight(5), y: 0.5)])) == [.hold])
    }

    @Test("Moving away from the edge releases the hold (a pointer move that starts at the edge)")
    func movedAway() {
        var r = EdgeRecognizer(surface: surface)
        _ = r.process(frame(0, [finger(x: fromRight(5), y: 0.5)]))
        #expect(r.process(frame(0.05, [finger(x: fromRight(9), y: 0.5 + 1 / 96)])) == [.release(.movedAway)])
    }

    @Test("A button press makes the held touch a click for good")
    func click() {
        var r = EdgeRecognizer(surface: surface)
        _ = r.process(frame(0, [finger(x: fromRight(5), y: 0.5)]))
        #expect(r.buttonPressed() == [.release(.click)])
        // Pressing hard moves the finger; it must not become a slider anyway.
        #expect(r.process(frame(0.1, [finger(x: fromRight(5), y: 0.6)])) == [])
    }

    @Test("A touch that starts outside every strip never claims, even when it slides into one")
    func originRule() {
        var r = EdgeRecognizer(surface: surface)
        #expect(r.process(frame(0, [finger(x: 0.5, y: 0.5)])) == [])
        #expect(r.process(frame(0.1, [finger(x: fromRight(2), y: 0.5)])) == [])
        #expect(r.process(frame(0.2, [finger(x: fromRight(2), y: 0.8)])) == [])
    }

    @Test("A wide contact is a palm and is ignored; a finger beside it still works")
    func palm() {
        var r = EdgeRecognizer(surface: surface)
        #expect(r.process(frame(0, [finger(9, x: fromRight(5), y: 0.4, width: 14)])) == [])
        #expect(r.process(frame(0.01, [finger(9, x: fromRight(5), y: 0.4, width: 14), finger(x: 0.03, y: 0.5)])) == [.hold])
    }

    /// Changed 19 Dec 2026: corners and edges don't overlap. A touch that starts in a corner with
    /// an action stays the corner's however it moves; an empty corner leaves its square to the edges,
    /// and there the direction of movement picks the edge.
    @Test("A corner with an action keeps its touches; an empty one lets the edges have them")
    func corner() {
        let x0 = fromRight(4), y0 = 4.0 / 96
        var r = EdgeRecognizer(surface: surface)
        #expect(r.process(frame(0, [finger(x: x0, y: y0)])) == [.hold, .cornerTouch(.bottomRight)])
        let moved = r.process(frame(0.05, [finger(x: x0 - 6 / 156, y: y0)])) + r.process(frame(0.1, [finger(x: x0 - 12 / 156, y: y0)]))
        #expect(!moved.contains { if case .claim = $0 { true } else { false } })

        var config = EdgeRecognizerConfig()
        config.corners.remove(.bottomRight)
        var empty = EdgeRecognizer(surface: surface, config: config)
        #expect(empty.process(frame(0, [finger(x: x0, y: y0)])) == [.hold])
        // Moving left along the bottom edge is "away" for the right edge.
        #expect(empty.process(frame(0.05, [finger(x: x0 - 6 / 156, y: y0)])).first == .claim(.bottom))
    }
}

@Suite("RelativeSlider")
struct RelativeSliderTests {
    @Test("Moves relative to the start, ticks per step, end stop at the limits")
    func steps() {
        var s = RelativeSlider(value: 0.5, steps: 16, spanMM: 64) // 4 mm per step
        #expect(s.move(toAlongMM: 10) == nil) // first contact sets the reference only
        #expect(s.move(toAlongMM: 11) == nil)
        #expect(s.move(toAlongMM: 14) == .tick)
        #expect(s.step == 9)
        #expect(s.move(toAlongMM: 100) == .endStop)
        #expect(s.value == 1)
        s.endGesture()
        #expect(s.move(toAlongMM: 0) == nil) // a new touch starts from the current value
        #expect(s.value == 1)
    }
}

@Suite("EdgeRecognizer: fingers landing at the very edge")
struct EdgeLandingTests {
    let surface = Surface(widthMM: 156, heightMM: 96)

    func touch(_ t: Double, mmFromRight: Double, y mm: Double, width: Double) -> TouchFrame {
        TouchFrame(timestamp: t, deviceID: 1, touches: [
            Touch(id: 1, state: .touching, position: Point(x: 1 - mmFromRight / 156, y: mm / 96),
                  majorAxisMM: width + 1, minorAxisMM: width),
        ])
    }

    @Test("A contact that settles inwards while it widens is not a move away; a slow slide still claims")
    func settlingIsNotMovingAway() {
        var r = EdgeRecognizer(surface: surface)
        #expect(r.process(touch(0, mmFromRight: 0, y: 40, width: 3.7)) == [.hold])
        // Settles: the centre moves 4 mm inwards as the contact widens to 6.5 mm, barely any slide.
        #expect(r.process(touch(0.016, mmFromRight: 2, y: 40.2, width: 5.2)) == [])
        #expect(r.process(touch(0.032, mmFromRight: 4, y: 40.4, width: 6.5)) == [])
        // Slow slide along the edge.
        #expect(r.process(touch(0.200, mmFromRight: 4, y: 42, width: 6.5)) == [])
        #expect(r.process(touch(0.400, mmFromRight: 4, y: 43.5, width: 6.5)).first == .claim(.right))
    }

    @Test("Moving inwards without widening is a pointer move and releases")
    func movingAwayReleases() {
        var r = EdgeRecognizer(surface: surface)
        _ = r.process(touch(0, mmFromRight: 2, y: 40, width: 6.5))
        #expect(r.process(touch(0.05, mmFromRight: 6, y: 40.5, width: 6.5)) == [.release(.movedAway)])
    }

    @Test("A move straight away from the edge releases after 2 mm once the contact settled")
    func quickRelease() {
        var r = EdgeRecognizer(surface: surface)
        _ = r.process(touch(0, mmFromRight: 3, y: 40, width: 6.5))
        #expect(r.process(touch(0.008, mmFromRight: 4, y: 40, width: 6.5)) == [])
        #expect(r.process(touch(0.032, mmFromRight: 5.2, y: 40.2, width: 6.5)) == [.release(.movedAway)])
    }

    @Test("The quick release waits for the contact to stop widening")
    func quickReleaseWaitsForSettling() {
        var r = EdgeRecognizer(surface: surface)
        _ = r.process(touch(0, mmFromRight: 0, y: 40, width: 3.7))
        // Still widening: 2.5 mm inwards is settling, not a move away.
        #expect(r.process(touch(0.008, mmFromRight: 2.5, y: 40, width: 5.5)) == [])
        // Stopped widening but only 1 mm further: no release.
        #expect(r.process(touch(0.040, mmFromRight: 3.5, y: 40, width: 5.5)) == [])
    }

    @Test("A diagonal move is not released quickly; it may still be a slide")
    func diagonalIsNotQuick() {
        var r = EdgeRecognizer(surface: surface)
        _ = r.process(touch(0, mmFromRight: 3, y: 40, width: 6.5))
        #expect(r.process(touch(0.040, mmFromRight: 5.5, y: 41.5, width: 6.5)) == [])
    }
}

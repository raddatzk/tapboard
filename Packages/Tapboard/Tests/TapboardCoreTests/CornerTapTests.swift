import Testing
@testable import TapboardCore

@Suite("Corner double taps")
struct CornerTapTests {
    let surface = Surface(widthMM: 156, heightMM: 96)

    /// A frame with one finger at the given distances from the right and top edges, or none.
    func frame(_ t: Double, right: Double? = nil, top: Double = 4, id: Int32 = 1) -> TouchFrame {
        guard let right else { return TouchFrame(timestamp: t, deviceID: 1, touches: []) }
        return TouchFrame(timestamp: t, deviceID: 1, touches: [
            Touch(id: id, state: .touching, position: Point(x: 1 - right / 156, y: 1 - top / 96),
                  majorAxisMM: 8, minorAxisMM: 7),
        ])
    }

    func run(_ frames: [TouchFrame]) -> [EdgeEvent] {
        var r = EdgeRecognizer(surface: surface)
        return frames.flatMap { r.process($0) }
    }

    func tap(at t: Double, right: Double = 5, id: Int32) -> [TouchFrame] {
        [frame(t, right: right, id: id), frame(t + 0.040, right: right, id: id), frame(t + 0.048)]
    }

    @Test("Two quick taps in a corner are a double tap; the touch is announced as a corner touch")
    func doubleTap() {
        let events = run(tap(at: 0, id: 1) + tap(at: 0.15, id: 2))
        #expect(events.filter { $0 == .cornerTouch(.topRight) }.count == 2)
        #expect(events.filter { $0 == .doubleTap(.topRight) }.count == 1)
    }

    @Test("Taps too far apart, a resting finger or a moving one are no double tap")
    func notDoubleTaps() {
        #expect(!run(tap(at: 0, id: 1) + tap(at: 0.5, id: 2)).contains(.doubleTap(.topRight)))
        let resting = [frame(0, right: 5), frame(0.4, right: 5), frame(0.408)] + tap(at: 0.5, id: 2)
        #expect(!run(resting).contains(.doubleTap(.topRight)))
        let moving = [frame(0, right: 5), frame(0.03, right: 9, top: 8), frame(0.04)] + tap(at: 0.15, id: 2)
        #expect(!run(moving).contains(.doubleTap(.topRight)))
    }

    /// Field log, 19 Dec 2026: deliberate taps while watching a film rested 98–317 ms, the second
    /// following 39 ms after the first lifted; at a 200 ms limit they were no taps at all.
    @Test("Slow, deliberate taps still make a double tap")
    func slowTaps() {
        let first = [frame(0, right: 5, id: 1), frame(0.31, right: 5, id: 1), frame(0.317)]
        let second = [frame(0.356, right: 5, id: 2), frame(0.66, right: 5, id: 2), frame(0.668)]
        #expect(run(first + second).filter { $0 == .doubleTap(.topRight) }.count == 1)
    }

    /// Field log, 19 Dec 2026: with a 480 ms window the second tap touched down 460 ms after the
    /// first lifted, and the window's timer ran out while it was still resting: two single taps.
    @Test("The window running out during the second tap doesn't split the double tap")
    func expiryDuringSecondTap() {
        var config = EdgeRecognizerConfig()
        config.doubleTapWindow = 0.48
        var r = EdgeRecognizer(surface: surface, config: config)
        var events: [EdgeEvent] = []
        for f in [frame(0, right: 5, id: 1), frame(0.32, right: 5, id: 1), frame(0.323)] { events += r.process(f) }
        events += r.process(frame(0.783, right: 5, id: 2))   // 460 ms after the lift
        events += r.expireTaps(at: 0.834)                      // the timer, 511 ms after the lift
        for f in [frame(0.9, right: 5, id: 2), frame(1.01)] { events += r.process(f) }
        events += r.expireTaps(at: 2)
        #expect(events.filter { $0 == .doubleTap(.topRight) }.count == 1)
        #expect(!events.contains(.tap(.topRight)))
    }

    /// Field log, 19 Dec 2026: clicked pairs in a corner with only a double tap came 0.8–1.0 s apart.
    @Test("A corner with only a double tap waits up to a second for the second tap; one with a single tap doesn't")
    func doubleOnlyWindow() {
        func pair(gap: Double, doubleOnly: Bool) -> [EdgeEvent] {
            var config = EdgeRecognizerConfig()
            config.doubleTapWindow = 0.48
            if doubleOnly { config.doubleOnlyCorners = [.topRight] }
            var r = EdgeRecognizer(surface: surface, config: config)
            var events: [EdgeEvent] = []
            for f in [frame(0, right: 5, id: 1), frame(0.25, right: 5, id: 1), frame(0.258)] { events += r.process(f) }
            events += r.expireTaps(at: 0.258 + 0.51) // the engine's timer after the short window
            let start = 0.258 + gap
            for f in [frame(start, right: 5, id: 2), frame(start + 0.25, right: 5, id: 2), frame(start + 0.258)] { events += r.process(f) }
            events += r.expireTaps(at: start + 2)
            return events
        }
        #expect(pair(gap: 0.95, doubleOnly: true).filter { $0 == .doubleTap(.topRight) }.count == 1)
        #expect(!pair(gap: 1.1, doubleOnly: true).contains(.doubleTap(.topRight)))
        #expect(!pair(gap: 0.8, doubleOnly: false).contains(.doubleTap(.topRight)))
    }

    /// Field report, 19 Dec 2026: a finger resting in the corner and clicking twice did nothing; the
    /// touch was given up as resting and its clicks went to the app.
    @Test("A finger resting in a corner and clicking twice is a double tap")
    func restingClicks() {
        var r = EdgeRecognizer(surface: surface)
        var events: [EdgeEvent] = []
        events += r.process(frame(0, right: 5))
        events += r.process(frame(0.5, right: 5)) // rested past a tap
        #expect(!events.contains { if case .release = $0 { true } else { false } })
        events += r.cornerClicked(at: 0.6)
        events += r.process(frame(0.7, right: 5.5))
        events += r.cornerClicked(at: 0.9)
        events += r.process(frame(1.0, right: 5)) + r.process(frame(1.01))
        #expect(events.filter { $0 == .doubleTap(.topRight) }.count == 1)
        #expect(events.last == .release(.lifted))
    }

    @Test("A tap whose tap-to-click click arrives before its lift counts once")
    func tapToClickBeforeLift() {
        var r = EdgeRecognizer(surface: surface)
        var events: [EdgeEvent] = []
        events += r.process(frame(0, right: 5, id: 1)) + r.cornerClicked(at: 0.04) + r.process(frame(0.048))
        events += r.expireTaps(at: 1)
        #expect(events.filter { $0 == .tap(.topRight) }.count == 1)
        events += r.process(frame(2, right: 5, id: 2)) + r.cornerClicked(at: 2.04) + r.process(frame(2.048))
        events += r.process(frame(2.15, right: 5, id: 3)) + r.process(frame(2.19, right: 5, id: 3)) + r.process(frame(2.198))
        #expect(events.filter { $0 == .doubleTap(.topRight) }.count == 1)
    }

    @Test("A resting corner finger that moves off gives the pointer back")
    func restingMoves() {
        var r = EdgeRecognizer(surface: surface)
        _ = r.process(frame(0, right: 5)) + r.process(frame(0.5, right: 5))
        #expect(r.process(frame(0.6, right: 10, top: 6)) == [.release(.movedAway)])
        #expect(r.cornerClicked(at: 0.7).isEmpty)
    }

    @Test("A triple tap is one double tap")
    func tripleTap() {
        let events = run(tap(at: 0, id: 1) + tap(at: 0.15, id: 2) + tap(at: 0.3, id: 3))
        #expect(events.filter { $0 == .doubleTap(.topRight) }.count == 1)
    }

    @Test("A tap outside the strips but inside the corner square still counts, and is resolved")
    func cornerSquare() {
        let events = run([frame(0, right: 16, top: 16), frame(0.04, right: 16, top: 16), frame(0.048),
                          frame(0.15, right: 16, top: 16, id: 2), frame(0.19, right: 16, top: 16, id: 2), frame(0.198)])
        #expect(events.contains(.doubleTap(.topRight)))
        #expect(events.filter { $0 == .hold }.count == events.filter { if case .release = $0 { true } else { false } }.count)
    }

    @Test("Recorded: 8 double taps in the top-right corner")
    func recorded() throws {
        let events = try TraceFixture("corner-double-tap").events()
        #expect(events.filter { $0 == .doubleTap(.topRight) }.count == 8)
        #expect(events.claims.isEmpty)
    }

    @Test("Recorded: no double taps in normal use", arguments: [
        "pointing-near-right-edge", "scroll-two-finger", "palm-while-typing", "three-finger-gestures",
        "click-near-edge", "force-click-near-edge", "right-edge-slide", "bottom-edge-swipe",
    ])
    func noFalseDoubleTaps(trace: String) throws {
        let taps = try TraceFixture(trace).events().filter { if case .doubleTap = $0 { true } else { false } }
        #expect(taps.isEmpty, "\(trace): \(taps)")
    }
}

@Suite("SwipeTrigger")
struct SwipeTriggerTests {
    @Test("Fires once per gesture after the distance, in the direction moved")
    func firesOnce() {
        var swipe = SwipeTrigger(distanceMM: 10)
        #expect(swipe.move(toAlongMM: 50) == nil)
        #expect(swipe.move(toAlongMM: 55) == nil)
        #expect(swipe.move(toAlongMM: 61) == .forward)
        #expect(swipe.move(toAlongMM: 80) == nil)
        swipe.endGesture()
        #expect(swipe.move(toAlongMM: 80) == nil)
        #expect(swipe.move(toAlongMM: 69) == .backward)
    }

    @Test("Recorded: the bottom edge swipes are claimed by the bottom edge")
    func recordedSwipes() throws {
        let events = try TraceFixture("bottom-edge-swipe").events()
        var swipe = SwipeTrigger()
        var fired: [SwipeTrigger.Direction] = []
        for event in events {
            switch event {
            case let .slide(.bottom, along): if let d = swipe.move(toAlongMM: along) { fired.append(d) }
            case .end(.bottom): swipe.endGesture()
            default: break
            }
        }
        #expect(!fired.isEmpty)
        #expect(Set(events.claims) == [.bottom])
    }
}

@Suite("Corner taps and long presses")
struct CornerGestureTests {
    let surface = Surface(widthMM: 156, heightMM: 96)

    func frame(_ t: Double, right: Double? = nil, top: Double = 4, id: Int32 = 1) -> TouchFrame {
        guard let right else { return TouchFrame(timestamp: t, deviceID: 1, touches: []) }
        return TouchFrame(timestamp: t, deviceID: 1, touches: [
            Touch(id: id, state: .touching, position: Point(x: 1 - right / 156, y: 1 - top / 96),
                  majorAxisMM: 8, minorAxisMM: 7),
        ])
    }

    func recognizer(double: Set<Corner> = [.topRight], long: Set<Corner> = []) -> EdgeRecognizer {
        var config = EdgeRecognizerConfig()
        config.doubleTapCorners = double
        config.longPressCorners = long
        return EdgeRecognizer(surface: surface, config: config)
    }

    @Test("Without a double tap in the corner, a single tap fires at its lift")
    func immediateTap() {
        var r = recognizer(double: [])
        let events = [frame(0, right: 5), frame(0.04, right: 5), frame(0.048)].flatMap { r.process($0) }
        #expect(events.contains(.tap(.topRight)))
    }

    @Test("With a double tap, a single tap waits for the window, then fires once")
    func delayedTap() {
        var r = recognizer()
        let events = [frame(0, right: 5), frame(0.04, right: 5), frame(0.048)].flatMap { r.process($0) }
        #expect(!events.contains(.tap(.topRight)))
        #expect(r.hasPendingTap)
        #expect(r.expireTaps(at: 0.2) == [])
        #expect(r.expireTaps(at: 0.4) == [.tap(.topRight)])
        #expect(r.expireTaps(at: 0.5) == [])
    }

    @Test("A double tap reports no single taps")
    func doubleTapHasNoSingles() {
        var r = recognizer()
        let frames = [frame(0, right: 5), frame(0.04, right: 5), frame(0.048),
                      frame(0.15, right: 5, id: 2), frame(0.19, right: 5, id: 2), frame(0.198)]
        var events = frames.flatMap { r.process($0) }
        events += r.expireTaps(at: 1)
        #expect(events.filter { $0 == .doubleTap(.topRight) }.count == 1)
        #expect(!events.contains(.tap(.topRight)))
    }

    @Test("A resting finger is a long press, ended at its lift; the hold is resolved")
    func longPress() {
        var r = recognizer(long: [.topRight])
        var events: [EdgeEvent] = []
        for t in stride(from: 0.0, through: 0.6, by: 0.008) { events += r.process(frame(t, right: 5)) }
        #expect(events.filter { $0 == .longPress(.topRight) }.count == 1)
        #expect(!events.contains(.longPressEnded(.topRight)))
        events += r.process(frame(0.7))
        #expect(events.suffix(2) == [.longPressEnded(.topRight), .release(.lifted)])
        #expect(!events.contains(.tap(.topRight)))
    }

    @Test("No long press where none is set up, or when the finger moves")
    func noLongPress() {
        var plain = recognizer()
        var moving = recognizer(long: [.topRight])
        var events: [EdgeEvent] = []
        for t in stride(from: 0.0, through: 0.6, by: 0.008) {
            events += plain.process(frame(t, right: 5))
            events += moving.process(frame(t, right: 5 + t * 20, top: 4 + t * 20))
        }
        #expect(!events.contains { if case .longPress = $0 { true } else { false } })
    }

    @Test("Recorded traces: no long presses in normal use even with every corner enabled", arguments: [
        "pointing-near-right-edge", "scroll-two-finger", "palm-while-typing", "three-finger-gestures",
        "right-edge-slide", "bottom-edge-swipe", "left-edge-slide", "top-edge-slide",
    ])
    func noFalseLongPresses(trace: String) throws {
        var config = EdgeRecognizerConfig()
        config.longPressCorners = Set(Corner.allCases)
        let events = try TraceFixture(trace).events(config: config)
        #expect(!events.contains { if case .longPress = $0 { true } else { false } }, "\(trace)")
    }
}

@Suite("Corner tap rhythms")
struct TapRhythmTests {
    let surface = Surface(widthMM: 156, heightMM: 96)

    var config: EdgeRecognizerConfig {
        var config = EdgeRecognizerConfig()
        config.patternCorners = [.topRight]
        config.longPressCorners = []
        return config
    }

    /// A touch in the top-right corner resting `duration` seconds.
    func touch(at t: Double, for duration: Double, id: Int32) -> [TouchFrame] {
        let finger = Touch(id: id, state: .touching, position: Point(x: 1 - 5.0 / 156, y: 1 - 4.0 / 96),
                           majorAxisMM: 8, minorAxisMM: 7)
        var frames: [TouchFrame] = []
        var time = t
        while time < t + duration {
            frames.append(TouchFrame(timestamp: time, deviceID: 1, touches: [finger]))
            time += 0.008
        }
        return frames + [TouchFrame(timestamp: t + duration, deviceID: 1, touches: [])]
    }

    func run(_ frames: [TouchFrame], until end: Double) -> [EdgeEvent] {
        var r = EdgeRecognizer(surface: surface, config: config)
        return frames.flatMap { r.process($0) } + r.expireTaps(at: end)
    }

    @Test("Short, short, long is reported once the rhythm pauses")
    func shortShortLong() {
        let frames = touch(at: 0, for: 0.05, id: 1) + touch(at: 0.2, for: 0.05, id: 2) + touch(at: 0.4, for: 0.4, id: 3)
        let events = run(frames, until: 0.9)
        #expect(events.filter { if case .pattern = $0 { true } else { false } } == [])
        let later = run(frames, until: 1.3)
        #expect(later.filter { if case .pattern = $0 { true } else { false } } == [.pattern(.topRight, "..-")])
    }

    @Test("In a rhythm corner one tap is “.”, and there is no double tap or long press")
    func singleTap() {
        let events = run(touch(at: 0, for: 0.05, id: 1), until: 1)
        #expect(events.contains(.pattern(.topRight, ".")))
        #expect(!events.contains { if case .doubleTap = $0 { true } else if case .longPress = $0 { true } else { false } })
    }

    @Test("A touch resting longer than a long tap ends the rhythm without a symbol")
    func tooLong() {
        let frames = touch(at: 0, for: 0.05, id: 1) + touch(at: 0.2, for: 1.2, id: 2)
        let events = run(frames, until: 2)
        #expect(events.filter { if case .pattern = $0 { true } else { false } } == [.pattern(.topRight, ".")])
    }

    @Test("The layout reads tap, double and long as rhythms")
    func layoutFallbacks() {
        let zone = CornerZone(tap: .builtin(.mute), double: .builtin(.playPause), long: .builtin(.nextTrack),
                              patterns: ["..-": .builtin(.previousTrack)])
        #expect(zone.action(forPattern: ".") == .builtin(.mute))
        #expect(zone.action(forPattern: "..") == .builtin(.playPause))
        #expect(zone.action(forPattern: "-") == .builtin(.nextTrack))
        #expect(zone.action(forPattern: "..-") == .builtin(.previousTrack))
        #expect(zone.action(forPattern: "---") == nil)
        let config = Layout(corners: [.topRight: zone]).recognizerConfig(base: EdgeRecognizerConfig())
        #expect(config.patternCorners == [.topRight])
        #expect(config.longPressCorners.isEmpty && config.doubleTapCorners.isEmpty)
        #expect(CornerZone.isPattern("..-") && !CornerZone.isPattern("..x") && !CornerZone.isPattern(""))
    }
}

import Testing
import TapboardCore

/// The recognizer against real recordings: every edge slide is claimed on the right edge, and
/// none of the normal-use traces claims anything.
@Suite("EdgeRecognizer on recorded traces")
struct EdgeRecognizerTraceTests {
    @Test("Slides along an edge are claimed on that edge", arguments: [
        ("right-edge-slide", Edge.right),
        ("left-edge-slide", Edge.left),
        ("top-edge-slide", Edge.top),
        ("bottom-edge-swipe", Edge.bottom),
    ])
    func slidesAreClaimed(trace: String, edge: Edge) throws {
        let claims = try TraceFixture(trace).events().claims
        #expect(!claims.isEmpty, "\(trace): no claim")
        #expect(claims.allSatisfy { $0 == edge }, "\(trace): claimed \(claims)")
    }

    @Test("Normal use never becomes a slider", arguments: [
        "pointing-near-right-edge",
        "scroll-two-finger",
        "palm-while-typing",
        "three-finger-gestures",
        "corner-double-tap",
    ])
    func normalUseIsNotClaimed(trace: String) throws {
        let claims = try TraceFixture(trace).events().claims
        #expect(claims.isEmpty, "\(trace): claimed \(claims)")
    }

    @Test("Clicks at the edge never become a slider once their button went down")
    func clicksAreNotClaimed() throws {
        // The traces carry no button events; a click presses within the first frames of its
        // touch. Simulate that: press as soon as a touch is held.
        for name in ["click-near-edge", "force-click-near-edge"] {
            let trace = try TraceFixture(name)
            var recognizer = EdgeRecognizer(surface: trace.surface)
            var claims: [Edge] = []
            for frame in trace.frames {
                let events = recognizer.process(frame)
                claims += events.claims
                if events.contains(.hold) { _ = recognizer.buttonPressed() }
            }
            #expect(claims.isEmpty, "\(name): claimed \(claims)")
        }
    }

    @Test("Palms resting in the right strip while typing are filtered, not held")
    func palmsAreNotHeld() throws {
        let events = try TraceFixture("palm-while-typing").events()
        let holds = events.filter { $0 == .hold }.count
        let palmReleases = events.filter { $0 == .release(.palm) }.count
        // A palm may land narrow and spread; it is released as a palm then. Nothing else holds.
        #expect(holds == palmReleases, "holds \(holds), released as palm \(palmReleases): \(events)")
    }

    @Test("A palm grazing the right edge is never held")
    func grazingPalmIsIgnored() throws {
        let events = try TraceFixture("palm-light-right-edge").events()
        #expect(events.isEmpty, "\(events)")
    }

    @Test("The lightest finger slides still work")
    func lightFingersAreClaimed() throws {
        let events = try TraceFixture("light-finger-right-edge").events()
        // 13 touches; one only tapped the edge.
        #expect(events.claims == Array(repeating: .right, count: 12), "\(events.claims)")
        #expect(!events.contains(.release(.palm)))
    }

    @Test("Every hold ends in a claim or a release")
    func holdsAreResolved() throws {
        for name in ["right-edge-slide", "click-near-edge", "corner-double-tap", "palm-while-typing", "bottom-edge-swipe"] {
            let events = try TraceFixture(name).events()
            let holds = events.filter { $0 == .hold }.count
            let resolved = events.filter {
                switch $0 {
                case .claim, .release: true
                default: false
                }
            }.count
            #expect(holds == resolved, "\(name): \(holds) holds, \(resolved) claims/releases")
        }
    }
}

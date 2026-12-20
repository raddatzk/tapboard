import Testing
import TapboardCore

/// Edges split into halves (20 Dec 2026): each half has its own control or none, and a touch belongs
/// to the half it starts in.
@Suite("Split edges")
struct SplitEdgeTests {
    private let surface = Surface(widthMM: 156, heightMM: 96)
    private let upperOff = EdgeZone.split(lower: .level(.volume), upper: .off)

    private func frame(_ t: Double, x: Double, y: Double) -> TouchFrame {
        TouchFrame(timestamp: t, deviceID: 1, touches: [
            Touch(id: 1, state: .touching, position: Point(x: x, y: y), majorAxisMM: 8, minorAxisMM: 7),
        ])
    }

    private func recognizer(_ zone: EdgeZone, on edge: Edge = .right) -> EdgeRecognizer {
        EdgeRecognizer(surface: surface, config: Layout(edges: [edge: zone]).recognizerConfig(base: EdgeRecognizerConfig()))
    }

    @Test("A touch in the unused half is normal trackpad use, even when it slides into the other")
    func unusedHalf() {
        var r = recognizer(upperOff)
        #expect(r.process(frame(0, x: 0.98, y: 0.7)) == [])
        #expect(r.process(frame(0.1, x: 0.98, y: 0.6)) == [])
        #expect(r.process(frame(0.2, x: 0.98, y: 0.2)) == [])
    }

    @Test("A slide belongs to the half it started in and may run past the middle")
    func usedHalf() {
        var r = recognizer(upperOff)
        #expect(r.process(frame(0, x: 0.98, y: 0.3)) == [.hold])
        #expect(r.process(frame(0.1, x: 0.98, y: 0.45)).first == .claim(.right))
        #expect(r.claimedHalf == .lower)
        #expect(r.process(frame(0.2, x: 0.98, y: 0.8)) == [.slide(.right, alongMM: 0.8 * 96)])
        #expect(r.claimedHalf == .lower)
    }

    @Test("Both halves in use: the start decides, left and right on the top and bottom edges")
    func bothHalves() {
        var r = recognizer(.split(lower: .level(.volume), upper: .level(.brightness)), on: .bottom)
        _ = r.process(frame(0, x: 0.7, y: 0.02))
        #expect(r.process(frame(0.1, x: 0.6, y: 0.02)).first == .claim(.bottom))
        #expect(r.claimedHalf == .upper)
    }

    @Test("An edge with both halves off is off; halves of a whole edge are the edge itself")
    func zones() {
        #expect(EdgeZone.split(lower: .off, upper: .off).isOff)
        #expect(!upperOff.isOff)
        #expect(upperOff[.lower] == .level(.volume) && upperOff[.upper] == .off)
        #expect(EdgeZone.level(.volume)[.upper] == .level(.volume))
        #expect(upperOff.parts == [.level(.volume), .off])
        let config = Layout(edges: [.right: upperOff, .left: .level(.brightness)]).recognizerConfig(base: EdgeRecognizerConfig())
        #expect(config.edges == [.left, .right])
        #expect(config.edgeHalves == [.right: [.lower]])
    }

    @Test("Setting a half splits the edge; setting a split edge keeps the other half")
    func setting() {
        var zone = EdgeZone.level(.volume)
        zone[.upper] = .off
        #expect(zone == upperOff)
        zone[.upper] = .level(.brightness)
        #expect(zone == .split(lower: .level(.volume), upper: .level(.brightness)))
    }
}

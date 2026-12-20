import Testing
import TapboardCore

/// Palms the width alone doesn't give away (spike round 6, 20 Dec 2026): a palm grazing the edge is
/// as narrow as a finger, but lands longer than a fingertip that touches this lightly.
@Suite("PalmFilter")
struct PalmFilterTests {
    private func frame(_ width: Double, _ length: Double, density: Double) -> TouchFrame {
        TouchFrame(timestamp: 0, deviceID: 1, touches: [
            Touch(id: 1, state: .touching, position: Point(x: 0.99, y: 0.5),
                  majorAxisMM: length, minorAxisMM: width, density: density),
        ])
    }

    private let empty = TouchFrame(timestamp: 0, deviceID: 1, touches: [])

    @Test("A landing longer than a fingertip at that pressure is a palm", arguments: [
        (6.3, 13.2, 0.48), (6.7, 10.5, 0.50), (7.6, 10.0, 0.57), (7.1, 11.9, 0.62), (8.3, 10.8, 0.47),
        (8.5, 11.8, 0.70), (9.2, 14.7, 0.92), // firmer, from the second log
    ])
    func grazingPalm(width: Double, length: Double, density: Double) {
        var filter = PalmFilter(maxLightLandingMM: 9.5)
        #expect(filter.fingers(in: frame(width, length, density: density)).isEmpty)
        // It stays one until it lifts, whatever it looks like meanwhile.
        #expect(filter.fingers(in: frame(6, 7, density: 1.2)).isEmpty)
        #expect(filter.fingers(in: empty).isEmpty)
        #expect(filter.fingers(in: frame(6, 7, density: 1.2)).count == 1)
    }

    @Test("Short light landings, pressed ones and frames without a density are fingers", arguments: [
        (6.0, 8.6, 0.53), (5.1, 8.5, 0.48), (8.8, 10.2, 0.95), (7.0, 12.0, 0.0),
    ])
    func fingers(width: Double, length: Double, density: Double) {
        var filter = PalmFilter(maxLightLandingMM: 9.5)
        #expect(filter.fingers(in: frame(width, length, density: density)).count == 1)
    }

    @Test("Only the landing counts: a finger smeared long by a fast slide stays a finger")
    func smearedFinger() {
        var filter = PalmFilter(maxLightLandingMM: 9.5)
        #expect(filter.fingers(in: frame(6, 8, density: 0.5)).count == 1)
        #expect(filter.fingers(in: frame(6, 14, density: 0.5)).count == 1)
    }

    @Test("Without a limit for light landings only the width counts")
    func widthOnly() {
        var filter = PalmFilter()
        #expect(filter.fingers(in: frame(7, 13, density: 0.5)).count == 1)
    }
}

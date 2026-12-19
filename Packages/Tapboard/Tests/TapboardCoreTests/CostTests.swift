import Foundation
import Testing
import TapboardCore

/// Frames arrive at 125 Hz while a finger is on the pad (CONCEPT.md "Open questions & risks": CPU
/// and battery). The recognizers must stay far below a frame's 8 ms.
@Suite("Cost per frame")
struct CostTests {
    @Test("The edge recognizer handles a frame in well under 50 µs")
    func edgeRecognizer() throws {
        let traces = try ["right-edge-slide", "scroll-two-finger", "palm-while-typing", "corner-double-tap", "three-finger-gestures"]
            .map { try TraceFixture($0) }
        let rounds = 40
        var frames = 0
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<rounds {
                for trace in traces {
                    var recognizer = EdgeRecognizer(surface: trace.surface)
                    for frame in trace.frames { _ = recognizer.process(frame) }
                    frames += trace.frames.count
                }
            }
        }
        let perFrame = Double(elapsed.components.attoseconds) / 1e12 / Double(frames) + Double(elapsed.components.seconds) * 1e6 / Double(frames)
        print(String(format: "cost: edge recognizer %.2f µs per frame (%d frames)", perFrame, frames))
        #expect(perFrame < 50)
    }

    @Test("The grid recognizer handles a frame in well under 50 µs")
    func gridRecognizer() {
        let surface = Surface(widthMM: 160, heightMM: 115)
        var recognizer = GridRecognizer(grid: .numpad, surface: surface)
        var frames: [TouchFrame] = []
        for i in 0..<5000 {
            let t = Double(i) * 0.008
            let touches = (i / 20) % 3 == 0 ? [] : [
                Touch(id: Int32(i / 20), state: .touching, position: Point(x: 0.3, y: 0.4), majorAxisMM: 8, minorAxisMM: 7),
                Touch(id: Int32(i / 20) + 1000, state: .touching, position: Point(x: 0.6, y: 0.7), majorAxisMM: 8, minorAxisMM: 7),
            ]
            frames.append(TouchFrame(timestamp: t, deviceID: 2, touches: touches))
        }
        let elapsed = ContinuousClock().measure { for frame in frames { _ = recognizer.process(frame) } }
        let perFrame = (Double(elapsed.components.seconds) * 1e6 + Double(elapsed.components.attoseconds) / 1e12) / Double(frames.count)
        print(String(format: "cost: grid recognizer %.2f µs per frame", perFrame))
        #expect(perFrame < 50)
    }
}

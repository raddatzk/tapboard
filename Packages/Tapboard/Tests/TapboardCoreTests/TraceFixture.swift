import Foundation
import TapboardCore

/// Touch traces recorded on a MacBook's built-in trackpad during the spike (`spike/tapspike record`).
/// Each covers one scenario: real edge gestures and the false positives they must not be confused with.
struct TraceFixture {
    let label: String
    let surface: Surface
    let frames: [TouchFrame]

    private struct File: Decodable {
        struct Device: Decodable { let id: UInt64; let widthMM: Double; let heightMM: Double }
        struct Frame: Decodable { let timestamp: Double; let touches: [Contact] }
        struct Contact: Decodable {
            let id: Int32, state: Int32
            let x: Double, y: Double, vx: Double, vy: Double
            let major: Double, minor: Double, size: Double, density: Double
        }
        let label: String
        let devices: [Device]
        let frames: [Frame]
    }

    init(_ name: String) throws {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Traces") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "Traces/\(name).json"])
        }
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        let device = file.devices[0]
        label = file.label
        surface = Surface(widthMM: device.widthMM, heightMM: device.heightMM)
        frames = file.frames.map { frame in
            TouchFrame(timestamp: frame.timestamp, deviceID: device.id, touches: frame.touches.map {
                Touch(id: $0.id, state: TouchState(rawValue: $0.state) ?? .notTracking,
                      position: Point(x: $0.x, y: $0.y), velocity: Point(x: $0.vx, y: $0.vy),
                      majorAxisMM: $0.major, minorAxisMM: $0.minor, size: $0.size, density: $0.density)
            })
        }
    }

    /// Runs the trace through a recognizer and returns every event it emitted. A recording can stop
    /// mid-touch, so an empty frame (everything lifted) is appended.
    func events(config: EdgeRecognizerConfig = EdgeRecognizerConfig()) -> [EdgeEvent] {
        var recognizer = EdgeRecognizer(surface: surface, config: config)
        let end = TouchFrame(timestamp: (frames.last?.timestamp ?? 0) + 0.008, deviceID: 0, touches: [])
        return (frames + [end]).flatMap { recognizer.process($0) }
    }
}

extension Array where Element == EdgeEvent {
    var claims: [Edge] {
        compactMap { if case let .claim(edge) = $0 { edge } else { nil } }
    }
}

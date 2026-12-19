import CMultitouch
import Foundation

// MARK: - devices

func commandDevices() {
    let devices = allDevices()
    print("\(devices.count) multitouch device(s)")
    for d in devices {
        let actuator = mt_actuator_create(d.id)
        var actuatorState = "none"
        if let actuator {
            let open = mt_actuator_open(actuator)
            actuatorState = open == 0 ? "opens" : "open failed (\(open))"
            if open == 0 { _ = mt_actuator_close(actuator) }
        }
        print(String(format: "[%d] id=%llu builtIn=%@ surface=%.1fx%.1f mm family=%d actuator=%@",
                     d.index, d.id, d.builtIn ? "yes" : "no",
                     Double(d.width) / 100, Double(d.height) / 100, d.family, actuatorState))
    }
}

// MARK: - frames

func describe(_ t: MTTouch) -> String {
    String(format: "#%d %@ x=%.3f y=%.3f v=(%.2f,%.2f) size=%.2f maj=%.1f min=%.1f ang=%.2f mm=(%.1f,%.1f) dens=%.2f finger=%d hand=%d",
           t.pathIndex, stateName(t.state), t.normalized.position.x, t.normalized.position.y,
           t.normalized.velocity.x, t.normalized.velocity.y, t.zTotal, t.majorAxis, t.minorAxis, t.angle,
           t.absolute.position.x, t.absolute.position.y, t.zDensity, t.fingerID, t.handID)
}

func commandFrames() {
    let devices = selectedDevices()
    let duration = doubleOption("--seconds", 10)
    let every = max(1, intOption("--every", 1))
    let lastCount = Locked([Int: Int]())
    let counter = Locked(0)
    print("printing frames for \(duration) s (Ctrl+C stops); touch the trackpad")
    startFrames(devices) { device, touches, timestamp, frame, _ in
        let previous = lastCount.with { counts -> Int in
            defer { counts[device] = touches.count }
            return counts[device] ?? 0
        }
        guard touches.count > 0 || previous > 0 else { return }
        let n = counter.with { c -> Int in c += 1; return c }
        guard n % every == 0 || touches.count != previous else { return }
        var line = String(format: "dev=%d frame=%d t=%.4f n=%d", device, frame, timestamp, touches.count)
        for t in touches { line += "\n    " + describe(t) }
        print(line)
    }
    runLoop(seconds: duration)
    stopFrames(devices)
}

// MARK: - record

struct TraceTouch: Codable {
    let id, state, finger, hand: Int32
    let x, y, vx, vy, size, angle, major, minor, mmX, mmY, density: Float
}

struct TraceFrame: Codable {
    let device: Int
    let frame: Int32
    let timestamp: Double
    let touches: [TraceTouch]
}

struct TraceDevice: Codable {
    let index: Int
    let id: UInt64
    let builtIn: Bool
    let widthMM, heightMM: Double
}

struct Trace: Codable {
    let label: String
    let note: String
    let recorded: Date
    let devices: [TraceDevice]
    let frames: [TraceFrame]
}

func traceTouch(_ t: MTTouch) -> TraceTouch {
    TraceTouch(id: t.pathIndex, state: t.state, finger: t.fingerID, hand: t.handID,
               x: t.normalized.position.x, y: t.normalized.position.y,
               vx: t.normalized.velocity.x, vy: t.normalized.velocity.y,
               size: t.zTotal, angle: t.angle, major: t.majorAxis, minor: t.minorAxis,
               mmX: t.absolute.position.x, mmY: t.absolute.position.y, density: t.zDensity)
}

/// Scenarios for --guided: real gestures and the false positives they must not be confused with.
let guidedScenarios: [(label: String, prompt: String)] = [
    ("right-edge-slide", "Slide one finger up and down along the RIGHT edge, a few times."),
    ("left-edge-slide", "Slide one finger up and down along the LEFT edge."),
    ("top-edge-slide", "Slide one finger left and right along the TOP edge."),
    ("bottom-edge-swipe", "Swipe left and right along the BOTTOM edge, short swipes."),
    ("corner-double-tap", "Double-tap the TOP-RIGHT corner a few times (pause between pairs)."),
    ("pointing-near-right-edge", "Move the pointer normally, starting some moves close to the right edge."),
    ("scroll-two-finger", "Scroll with two fingers, also near the right edge."),
    ("click-near-edge", "Click (press) and tap-to-click near the right and left edges."),
    ("palm-while-typing", "Type on the keyboard naturally, palms resting where they usually do."),
    ("three-finger-gestures", "Do a few three/four-finger swipes (Mission Control, spaces)."),
]

func commandRecord() {
    let devices = selectedDevices()
    let duration = doubleOption("--seconds", 6)
    let folder = URL(fileURLWithPath: option("--out") ?? "traces")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let recording = Locked<[TraceFrame]?>(nil)
    startFrames(devices) { device, touches, timestamp, frame, _ in
        recording.with { frames in
            guard frames != nil, !touches.isEmpty || frames?.last?.touches.isEmpty == false else { return }
            frames?.append(TraceFrame(device: device, frame: frame, timestamp: timestamp, touches: touches.map(traceTouch)))
        }
    }

    let scenarios: [(label: String, prompt: String)]
    if flag("--guided") {
        let only = option("--only").map { Set($0.split(separator: ",").map(String.init)) }
        scenarios = guidedScenarios.filter { only?.contains($0.label) ?? true }
    } else {
        scenarios = [(option("--label") ?? "trace", option("--note") ?? "")]
    }

    let traceDevices = devices.map {
        TraceDevice(index: $0.index, id: $0.id, builtIn: $0.builtIn, widthMM: Double($0.width) / 100, heightMM: Double($0.height) / 100)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601

    for (n, scenario) in scenarios.enumerated() {
        print("\n[\(n + 1)/\(scenarios.count)] \(scenario.label): \(scenario.prompt)")
        if interactive {
            print("Press Return to start, then do it for \(Int(duration)) s.", terminator: " ")
            _ = readLine()
        } else {
            print("Starting in 4 s, then do it for \(Int(duration)) s."); pause(4)
        }
        for c in (1...3).reversed() { print("\(c)…", terminator: " "); fflush(stdout); pause(1) }
        print("GO")
        recording.with { $0 = [] }
        pause(duration)
        let frames = recording.with { f -> [TraceFrame] in defer { f = nil }; return f ?? [] }
        let trace = Trace(label: scenario.label, note: scenario.prompt, recorded: Date(), devices: traceDevices, frames: frames)
        let file = folder.appendingPathComponent("\(scenario.label).json")
        do {
            try encoder.encode(trace).write(to: file)
            print("stop. \(frames.count) frames -> \(file.path)")
        } catch {
            print("could not write \(file.path): \(error)")
        }
    }
    stopFrames(devices)
}

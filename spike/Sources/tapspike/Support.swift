import CMultitouch
import Foundation

// MARK: - Command line

let arguments = Array(CommandLine.arguments.dropFirst())

func option(_ name: String) -> String? {
    guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
    return arguments[i + 1]
}

func doubleOption(_ name: String, _ fallback: Double) -> Double { option(name).flatMap(Double.init) ?? fallback }
func intOption(_ name: String, _ fallback: Int) -> Int { option(name).flatMap(Int.init) ?? fallback }
func flag(_ name: String) -> Bool { arguments.contains(name) }

/// "1-6,15,16" -> [1,2,3,4,5,6,15,16]
func intList(_ text: String) -> [Int] {
    text.split(separator: ",").flatMap { part -> [Int] in
        let bounds = part.split(separator: "-").compactMap { Int($0) }
        if bounds.count == 2 { return Array(bounds[0]...bounds[1]) }
        return bounds
    }
}

// MARK: - Time

let startNanos = DispatchTime.now().uptimeNanoseconds
@inline(__always) func nowNanos() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func seconds(since nanos: UInt64) -> Double { Double(nowNanos() &- nanos) / 1e9 }
func ms(_ nanos: Int64) -> Double { Double(nanos) / 1e6 }

// MARK: - Devices

let stateNames = ["notTracking", "startInRange", "hoverInRange", "makeTouch", "touching", "breakTouch", "lingerInRange", "outOfRange"]
func stateName(_ s: Int32) -> String { s >= 0 && Int(s) < stateNames.count ? stateNames[Int(s)] : "state\(s)" }
/// makeTouch, touching, breakTouch: the finger is on the surface.
func isOnSurface(_ s: Int32) -> Bool { s >= 3 && s <= 5 }

struct Device {
    let index: Int
    let ref: UnsafeMutableRawPointer
    let id: UInt64
    let builtIn: Bool
    let width: Int32   // 1/100 mm
    let height: Int32
    let family: Int32
}

func loadMultitouch() {
    let result = mt_load()
    if result == -1 { fatal("could not load MultitouchSupport.framework") }
    if result > 0 { print("warning: \(result) symbol(s) missing, see stderr") }
    if mt_touch_size() != 96 { print("warning: MTTouch is \(mt_touch_size()) bytes, expected 96") }
}

func allDevices() -> [Device] {
    (0..<Int(mt_device_count())).compactMap { i in
        guard let ref = mt_device_at(Int32(i)) else { return nil }
        var id: UInt64 = 0, w: Int32 = 0, h: Int32 = 0, fam: Int32 = 0
        _ = mt_device_id(ref, &id)
        _ = mt_device_dimensions(ref, &w, &h)
        _ = mt_device_family(ref, &fam)
        return Device(index: i, ref: ref, id: id, builtIn: mt_device_is_builtin(ref), width: w, height: h, family: fam)
    }
}

/// --device N selects one device, default: all.
func selectedDevices() -> [Device] {
    let devices = allDevices()
    if devices.isEmpty { fatal("no multitouch devices found") }
    if let n = option("--device").flatMap(Int.init) {
        guard let d = devices.first(where: { $0.index == n }) else { fatal("no device \(n)") }
        return [d]
    }
    return devices
}

// MARK: - Frame dispatch

/// Called on MultitouchSupport's own thread for every frame.
typealias FrameHandler = (_ device: Int, _ touches: UnsafeBufferPointer<MTTouch>, _ timestamp: Double, _ frame: Int32, _ arrival: UInt64) -> Void

var frameHandler: FrameHandler?
var deviceIndexByRef: [UnsafeMutableRawPointer: Int] = [:]

let contactCallback: MTContactCallback = { device, touches, count, timestamp, frame in
    let arrival = nowNanos()
    let index = device.flatMap { deviceIndexByRef[$0] } ?? -1
    let buffer = UnsafeBufferPointer(start: touches, count: Int(count))
    frameHandler?(index, buffer, timestamp, frame, arrival)
    return 0
}

func startFrames(_ devices: [Device], handler: @escaping FrameHandler) {
    frameHandler = handler
    for d in devices {
        deviceIndexByRef[d.ref] = d.index
        mt_register(d.ref, contactCallback)
        let status = mt_start(d.ref)
        if status != 0 { print("MTDeviceStart(device \(d.index)) returned \(status)") }
    }
}

func stopFrames(_ devices: [Device]) {
    for d in devices {
        _ = mt_stop(d.ref)
        mt_unregister(d.ref, contactCallback)
    }
}

// MARK: - Run loop

/// Runs the main run loop until the time is up or Ctrl+C is pressed.
func runLoop(seconds: Double) {
    var interrupted = false
    signal(SIGINT, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    source.setEventHandler { interrupted = true }
    source.resume()
    let end = Date(timeIntervalSinceNow: seconds)
    while !interrupted && Date() < end {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
    }
    source.cancel()
    signal(SIGINT, SIG_DFL)
}

func pause(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

let interactive = isatty(STDIN_FILENO) != 0

/// Asks the person at the trackpad; the answer lands in stdout so session logs keep it.
/// Without a terminal it returns nil immediately.
@discardableResult
func ask(_ question: String) -> String? {
    guard interactive else { return nil }
    print("  ? \(question) ", terminator: ""); fflush(stdout)
    let answer = readLine() ?? ""
    print("  answer: \(answer.isEmpty ? "-" : answer)")
    return answer
}

// MARK: - Stats

func summary(_ values: [Double], unit: String = "ms") -> String {
    guard !values.isEmpty else { return "n=0" }
    let s = values.sorted()
    func p(_ q: Double) -> Double { s[min(s.count - 1, Int(Double(s.count - 1) * q))] }
    return String(format: "n=%d min=%.2f median=%.2f p95=%.2f max=%.2f %@", s.count, s.first!, p(0.5), p(0.95), s.last!, unit)
}

func fatal(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

final class Locked<Value> {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func with<R>(_ body: (inout Value) -> R) -> R {
        lock.lock(); defer { lock.unlock() }
        return body(&value)
    }
}

import CMultitouch
import Foundation
import TapboardCore

/// A trackpad as MultitouchSupport reports it.
public struct Trackpad: Hashable, Sendable {
    /// The "Multitouch ID" from the IORegistry; also identifies the actuator.
    public let id: UInt64
    public let isBuiltIn: Bool
    public let surface: Surface
}

public enum MultitouchError: Error, CustomStringConvertible {
    case frameworkUnavailable
    case missingSymbols(Int)
    case noTrackpads

    public var description: String {
        switch self {
        case .frameworkUnavailable: "MultitouchSupport.framework could not be loaded"
        case let .missingSymbols(n): "MultitouchSupport.framework is missing \(n) symbol(s)"
        case .noTrackpads: "no trackpad found"
        }
    }
}

/// Raw touch frames from every trackpad, through the private MultitouchSupport.framework.
/// Needs no permission (spike/SPIKE.md). Frames arrive about every 8 ms on the framework's own
/// thread; the handler must be cheap and hand off to its own queue or actor.
///
/// The private framework is called only here and in Haptics (CONCEPT.md "Modules").
public final class Multitouch: @unchecked Sendable {
    public typealias FrameHandler = @Sendable (TouchFrame) -> Void

    public static let shared = Multitouch()

    private let lock = NSLock()
    private var devices: [(ref: UnsafeMutableRawPointer, trackpad: Trackpad)] = []
    private var running = false
    private var handler: FrameHandler?

    private init() {}

    /// Loads the framework and lists the trackpads.
    public func trackpads() throws -> [Trackpad] {
        let status = mt_load()
        if status == -1 { throw MultitouchError.frameworkUnavailable }
        if status > 0 { throw MultitouchError.missingSymbols(Int(status)) }
        return lock.withLock {
            if devices.isEmpty { devices = Self.enumerate() }
            return devices.map(\.trackpad)
        }
    }

    /// Starts delivering frames from every trackpad to `handler`.
    public func start(_ handler: @escaping FrameHandler) throws {
        guard try !trackpads().isEmpty else { throw MultitouchError.noTrackpads }
        lock.withLock {
            guard !running else { return }
            running = true
            self.handler = handler
            routing.withLock { state in
                state.handler = handler
                state.ids = Dictionary(uniqueKeysWithValues: devices.map { ($0.ref, $0.trackpad.id) })
            }
            for device in devices {
                mt_register(device.ref, contactCallback)
                _ = mt_start(device.ref)
            }
        }
    }

    public func stop() {
        lock.withLock {
            guard running else { return }
            running = false
            for device in devices {
                _ = mt_stop(device.ref)
                mt_unregister(device.ref, contactCallback)
            }
            routing.withLock { $0.handler = nil }
        }
    }

    /// Re-reads the trackpad list (a trackpad was connected or disconnected) and, if frames were
    /// being delivered, delivers them from the new list to the same handler. Returns the new list.
    @discardableResult
    public func reload() throws -> [Trackpad] {
        let handler = lock.withLock { running ? self.handler : nil }
        stop()
        lock.withLock {
            mt_reload_devices()
            devices = Self.enumerate()
        }
        if let handler, !(try trackpads().isEmpty) { try start(handler) }
        return try trackpads()
    }

    private static func enumerate() -> [(ref: UnsafeMutableRawPointer, trackpad: Trackpad)] {
        (0..<mt_device_count()).compactMap { index in
            guard let ref = mt_device_at(index) else { return nil }
            var id: UInt64 = 0, width: Int32 = 0, height: Int32 = 0
            _ = mt_device_id(ref, &id)
            _ = mt_device_dimensions(ref, &width, &height) // 1/100 mm
            let surface = Surface(widthMM: Double(width) / 100, heightMM: Double(height) / 100)
            return (ref, Trackpad(id: id, isBuiltIn: mt_device_is_builtin(ref), surface: surface))
        }
    }
}

// MARK: - C callback

/// The C callback cannot capture context, so it routes through this lock-protected state.
private struct Routing: @unchecked Sendable {
    var handler: Multitouch.FrameHandler?
    var ids: [UnsafeMutableRawPointer: UInt64] = [:]
}

private let routing = LockedRouting()

private final class LockedRouting: @unchecked Sendable {
    private let lock = NSLock()
    private var state = Routing()
    func withLock<R>(_ body: (inout Routing) -> R) -> R { lock.withLock { body(&state) } }
}

private let contactCallback: MTContactCallback = { device, touches, count, timestamp, _ in
    let (handler, id) = routing.withLock { state in (state.handler, device.flatMap { state.ids[$0] } ?? 0) }
    guard let handler else { return 0 }
    let buffer = UnsafeBufferPointer(start: touches, count: Int(count))
    let frame = TouchFrame(timestamp: timestamp, deviceID: id, touches: buffer.map { t in
        Touch(id: t.pathIndex,
              state: TouchState(rawValue: t.state) ?? .notTracking,
              position: Point(x: Double(t.normalized.position.x), y: Double(t.normalized.position.y)),
              velocity: Point(x: Double(t.normalized.velocity.x), y: Double(t.normalized.velocity.y)),
              majorAxisMM: Double(t.majorAxis), minorAxisMM: Double(t.minorAxis),
              size: Double(t.zTotal), density: Double(t.zDensity))
    })
    handler(frame)
    return 0
}

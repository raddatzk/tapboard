import ApplicationServices
import CoreGraphics
import Foundation

/// Keeps the pointer still while an edge touch is held, and swallows a slider's events
/// ("hold early, decide late", docs/CONCEPT.md "Touch recognition").
///
/// Dropping events alone does not stop the cursor: the WindowServer moves it before any tap sees the
/// event. So while holding, movement events are dropped *and* the cursor is warped back to where it
/// was when the finger touched down, right inside the movement tap (see `handleMovement`). The
/// movement tap only exists while holding, so tapboard isn't woken by every mouse move.
///
/// Clicks always pass while only holding; a button press is reported through `onButtonDown` so the
/// recognizer can turn the touch into a click. A `mouseUp` whose `mouseDown` passed is never dropped.
@MainActor
public final class InputGate {
    public enum Mode: Sendable {
        case idle
        /// Holding the cursor; clicks, scrolls and gestures pass.
        case holding
        /// A slider: every event of the touch is dropped.
        case claimed
    }

    public private(set) var mode: Mode = .idle

    /// What happened during the current or last hold (for debugging).
    public struct HoldStats: Sendable, CustomStringConvertible {
        public var movesDropped = 0
        public var movesPassed = 0
        public var warps = 0
        public var buttonsDownAtHold = 0
        /// How far the cursor jumped on release to catch up, in points.
        public var caughtUp = 0.0
        public var description: String {
            "moves dropped \(movesDropped), passed \(movesPassed), warps \(warps), buttons down at hold \(buttonsDownAtHold), caught up \(Int(caughtUp)) pt"
        }
    }

    public private(set) var holdStats = HoldStats()
    /// A mouse button went down while not claimed: passed, or dropped because a corner touch owns
    /// the clicks (then it is a click in that corner).
    public var onButtonDown: (@MainActor (_ dropped: Bool) -> Void)?

    private var mainTap: (port: CFMachPort, source: CFRunLoopSource)?
    private var movementTap: (port: CFMachPort, source: CFRunLoopSource)?
    private var heldLocation: CGPoint = .zero
    /// The pointer movement swallowed while only holding: where the cursor would be without the
    /// hold. A pointer move that starts in a strip is held until the recognizer decides (spike:
    /// 87–214 ms); on `release(catchUp: true)` the cursor jumps there, so no movement is lost.
    private var swallowed = CGVector(dx: 0, dy: 0)
    private var warpScheduled = false
    private var passedButtons: Set<Int64> = []
    /// Clicks are tapboard's while a corner touch may be a tap, and until shortly after it lifted:
    /// tap to click sends its click around the lift (see `suppressClicks`).
    private var clicksSuppressed = false
    private var clicksSuppressedUntil: Double?
    private var droppedButtons: Set<Int64> = []

    public init() {}

    /// "Device Control and Data Access" (formerly Accessibility), needed for the active event tap.
    public nonisolated static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that leads to the permission in System Settings.
    public nonisolated static func requestTrust() {
        // The value of kAXTrustedCheckOptionPrompt (a global var, not concurrency-safe in Swift 6).
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    public var isRunning: Bool { mainTap != nil }

    /// Installs the tap for clicks, scrolls and gestures. False without the permission.
    @discardableResult
    public func start() -> Bool {
        if mainTap != nil { return true }
        mainTap = makeTap(types: Self.mainTypes, callback: mainCallback)
        return mainTap != nil
    }

    public func stop() {
        release()
        remove(&mainTap)
    }

    /// A finger touched down in an edge strip: keep the cursor where it is, or put it back to
    /// `location` (where it was when the finger touched down, if the main actor got here late).
    public func hold(at location: CGPoint? = nil) {
        guard mode == .idle else { return }
        heldLocation = location ?? CGEvent(source: nil)?.location ?? .zero
        holdStats = HoldStats(buttonsDownAtHold: passedButtons.count)
        swallowed = CGVector(dx: 0, dy: 0)
        mode = .holding
        movementTap = makeTap(types: Self.movementTypes, callback: movementCallback)
        if location != nil { scheduleWarp() }
    }

    /// The held touch is a slider: drop all of its events.
    public func claim() {
        if mode == .idle { hold() }
        mode = .claimed
        scheduleWarp()
    }

    /// Back to normal. With `catchUp` (a pointer move that started in a strip) the cursor moves to
    /// where the swallowed movement would have taken it.
    public func release(catchUp: Bool = false) {
        guard mode != .idle else { return }
        let wasHolding = mode == .holding
        mode = .idle
        remove(&movementTap)
        guard catchUp, wasHolding, passedButtons.isEmpty, swallowed.dx != 0 || swallowed.dy != 0 else { return }
        let target = Self.onScreen(CGPoint(x: heldLocation.x + swallowed.dx, y: heldLocation.y + swallowed.dy),
                                   near: heldLocation)
        CGWarpMouseCursorPosition(target)
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        holdStats.caughtUp = Double(hypot(target.x - heldLocation.x, target.y - heldLocation.y))
    }

    /// `p`, or the nearest point on the display that holds `origin` if `p` is on no display.
    private static func onScreen(_ p: CGPoint, near origin: CGPoint) -> CGPoint {
        var count: UInt32 = 0
        var display: CGDirectDisplayID = 0
        if CGGetDisplaysWithPoint(p, 1, &display, &count) == .success, count > 0 { return p }
        guard CGGetDisplaysWithPoint(origin, 1, &display, &count) == .success, count > 0 else { return origin }
        let bounds = CGDisplayBounds(display)
        return CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX - 1), y: min(max(p.y, bounds.minY), bounds.maxY - 1))
    }

    /// A touch that may be a corner tap: drop clicks (tap to click) until `endClickSuppression`.
    public func suppressClicks() {
        clicksSuppressed = true
        clicksSuppressedUntil = nil
    }

    /// The corner touch lifted: keep dropping clicks a little longer, tap to click may still send one.
    public func endClickSuppression(after delay: Double = 0.35) {
        guard clicksSuppressed, clicksSuppressedUntil == nil else { return }
        clicksSuppressedUntil = ProcessInfo.processInfo.systemUptime + delay
    }

    private var isSuppressingClicks: Bool {
        guard clicksSuppressed else { return false }
        if let until = clicksSuppressedUntil, ProcessInfo.processInfo.systemUptime >= until {
            clicksSuppressed = false
            clicksSuppressedUntil = nil
        }
        return clicksSuppressed
    }

    // MARK: - Event handling

    private static let mainTypes: [CGEventType] = [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
        .scrollWheel,
    ] + [18, 19, 20, 29, 30, 31, 32, 34].compactMap { CGEventType(rawValue: $0) } // gestures, pressure
    private static let movementTypes: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]

    /// Returns true to drop the event.
    fileprivate func handleMain(type: CGEventType, button: Int64) -> Bool {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if mode == .claimed {
                droppedButtons.insert(button)
                return true
            }
            if isSuppressingClicks {
                droppedButtons.insert(button)
                onButtonDown?(true)
                return true
            }
            passedButtons.insert(button)
            onButtonDown?(false)
            return false
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if droppedButtons.remove(button) != nil { return true }
            passedButtons.remove(button)
            return false
        default:
            return mode == .claimed
        }
    }

    fileprivate func handleMovement(delta: CGVector) -> Bool {
        guard mode != .idle, passedButtons.isEmpty else {
            holdStats.movesPassed += 1
            return false
        }
        holdStats.movesDropped += 1
        if mode == .holding {
            swallowed.dx += delta.dx
            swallowed.dy += delta.dy
        }
        // Warp right here, inside the tap: deferring it to the next main-actor turn lets the cursor
        // visibly jump back and forth (field test, 19 Dec 2026). Kinara defers it but also hides the
        // cursor; the spike warped inside the tap on every move without stalls (max 9 ms).
        CGWarpMouseCursorPosition(heldLocation)
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        holdStats.warps += 1
        return true
    }

    fileprivate func reenable() {
        for tap in [mainTap, movementTap].compactMap({ $0 }) { CGEvent.tapEnable(tap: tap.port, enable: true) }
    }

    private func scheduleWarp() {
        guard !warpScheduled else { return }
        warpScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            warpScheduled = false
            guard mode != .idle else { return }
            CGWarpMouseCursorPosition(heldLocation)
            holdStats.warps += 1
            _ = CGAssociateMouseAndMouseCursorPosition(1) // ends the post-warp suppression interval
        }
    }

    // MARK: - Taps

    private func makeTap(types: [CGEventType], callback: CGEventTapCallBack) -> (port: CFMachPort, source: CFRunLoopSource)? {
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return (port, source)
    }

    private func remove(_ tap: inout (port: CFMachPort, source: CFRunLoopSource)?) {
        guard let current = tap else { return }
        CGEvent.tapEnable(tap: current.port, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), current.source, .commonModes)
        CFMachPortInvalidate(current.port)
        tap = nil
    }
}

// Tap callbacks run on the main run loop (the taps' sources are added there).

private func gate(_ userInfo: UnsafeMutableRawPointer?) -> InputGate? {
    userInfo.map { Unmanaged<InputGate>.fromOpaque($0).takeUnretainedValue() }
}

private let mainCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let gate = gate(userInfo) else { return Unmanaged.passUnretained(event) }
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { gate.reenable() }
        return Unmanaged.passUnretained(event)
    }
    let button = event.getIntegerValueField(.mouseEventButtonNumber)
    let drop = MainActor.assumeIsolated { gate.handleMain(type: type, button: button) }
    return drop ? nil : Unmanaged.passUnretained(event)
}

private let movementCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let gate = gate(userInfo) else { return Unmanaged.passUnretained(event) }
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { gate.reenable() }
        return Unmanaged.passUnretained(event)
    }
    let delta = CGVector(dx: event.getDoubleValueField(.mouseEventDeltaX), dy: event.getDoubleValueField(.mouseEventDeltaY))
    let drop = MainActor.assumeIsolated { gate.handleMovement(delta: delta) }
    return drop ? nil : Unmanaged.passUnretained(event)
}

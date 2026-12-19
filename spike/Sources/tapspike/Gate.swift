import CMultitouch
import AppKit
import CoreGraphics
import Foundation

// Claims single-finger touches that touch down in the right edge strip, drops the
// pointer/scroll/click/gesture events they produce, and measures:
// - whether the multitouch frame of a touch-down arrives before its first CGEvent,
// - how long the event tap callback takes (the latency tapboard adds to every event),
// - how many events a two-finger scroll that starts at the edge loses before it is released.
// While claimed, the finger's y position drives a fake 16-step slider with haptic ticks.

/// How a claimed touch keeps the pointer still. Round 1 showed that dropping events in a
/// session tap does NOT stop the cursor: the WindowServer has moved it already.
enum PointerHold: String {
    case drop       // only drop events in the tap (round 1)
    case decouple   // CGAssociateMouseAndMouseCursorPosition(false) while claimed
    case warp       // warp the cursor back to where the claim started on every move
    case hide       // hide the cursor while claimed, warp it back once on release
    case hybrid     // hold early, decide late: hold the cursor from touch-down, pass clicks,
                    // become a slider after --claim-after-mm along the edge with no button down
}

final class GateState {
    let lock = NSLock()
    var hold: PointerHold = .drop
    var claimLocation: CGPoint = .zero
    var edge: Float = 0.08
    var edgeMM: Float?            // overrides `edge` when set
    var widthMM: Float = 156
    var heightMM: Float = 96
    var palmMM: Float = 0         // ignore contacts with a larger major axis (0 = off)
    var claimAfterMM: Float = 0   // 0 = claim on touch-down; else after this much movement along the edge
    var windowMs: Double = 30     // never claim earlier than this after touch-down
    var steps = 16
    var tickID: Int32 = 6
    var stopID: Int32?            // end stop at the first and last step
    var actuator: UnsafeMutableRawPointer?
    var quiet = false
    var noBars = false            // print decisions, not the slider bar
    var cue = false               // play a sound when a touch lands in the edge strip

    var activeCount = 0
    var claimed = false
    var disqualified = false
    var origins: [Int32: (x: Float, y: Float)] = [:]
    var step = -1
    var droppedThisClaim = 0
    var pending = false
    var pendingStart: UInt64 = 0
    var pendingCursor: CGPoint = .zero
    var holding = false           // hybrid: cursor held at pendingCursor while undecided
    var clickMode = false         // hybrid: a button went down, this touch stays a click
    var buttonDown = false        // a mouseDown passed and its mouseUp hasn't yet
    var releaseMM: Float = 3      // hybrid: movement away from the edge that releases the hold

    var lastZeroFrameArrival: UInt64 = 0
    var touchDownArrival: UInt64 = 0
    var awaitingFirstEvent = false
    var lastStrayEventArrival: UInt64 = 0

    var touchDowns = 0
    var claims = 0
    var revokedClaims = 0
    var droppedInRevokedClaims = 0
    var strayEvents = 0
    var eventsBeforeTouchDown = 0
    var palmsIgnored = 0
    var pendingAbandoned = 0
    var clickTouches = 0
    var releasedAway = 0
    var holdBeforeRelease: [Double] = []
    var claimDelays: [Double] = []
    var claimDrift: [Double] = []
    var firstEventDelays: [Double] = []
    var tapCost: [Double] = []
    var dropped: [Int64: Int] = [:]
    var passed: [Int64: Int] = [:]
}

let gate = GateState()
var gateTap: CFMachPort?

let eventNames: [Int64: String] = [
    1: "leftMouseDown", 2: "leftMouseUp", 3: "rightMouseDown", 4: "rightMouseUp", 5: "mouseMoved",
    6: "leftMouseDragged", 7: "rightMouseDragged", 18: "rotate", 19: "beginGesture", 20: "endGesture",
    22: "scrollWheel", 25: "otherMouseDown", 26: "otherMouseUp", 27: "otherMouseDragged",
    29: "gesture", 30: "magnify", 31: "swipe", 32: "smartMagnify", 34: "pressure",
]
let movementTypes: Set<Int64> = [5, 6, 22]
/// Pointer movement only: momentum scrolling keeps sending scrollWheel after the fingers lift.
let pointerTypes: Set<Int64> = [5, 6]

func cursorLocation() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

func setClaimed(_ g: GateState, _ claimed: Bool) {
    guard g.claimed != claimed else { return }
    g.claimed = claimed
    switch g.hold {
    case .decouple:
        _ = CGAssociateMouseAndMouseCursorPosition(claimed ? 0 : 1)
    case .hide:
        if claimed {
            CGDisplayHideCursor(CGMainDisplayID())
        } else {
            CGWarpMouseCursorPosition(g.claimLocation)
            _ = CGAssociateMouseAndMouseCursorPosition(1)
            CGDisplayShowCursor(CGMainDisplayID())
        }
    case .drop, .warp, .hybrid:
        break
    }
}

/// Claims the touch; with warping, the cursor jumps back to `location` (where the finger touched down).
func claim(_ g: GateState, location: CGPoint, arrival: UInt64, originX: Float) {
    g.claimLocation = location
    setClaimed(g, true)
    g.claims += 1
    g.droppedThisClaim = 0
    g.claimDelays.append(ms(Int64(arrival) - Int64(g.touchDownArrival)))
    let now = cursorLocation()
    let drift = Double(hypot(now.x - location.x, now.y - location.y))
    g.claimDrift.append(drift)
    if g.hold == .warp {
        CGWarpMouseCursorPosition(location)
        _ = CGAssociateMouseAndMouseCursorPosition(1)
    }
    if !g.quiet {
        print(String(format: "claim (touch-down at x=%.3f) after %.0f ms, cursor had drifted %.0f pt", originX,
                     g.claimDelays.last!, drift))
    }
}

func gateFrame(device: Int, touches: UnsafeBufferPointer<MTTouch>, arrival: UInt64) {
    let g = gate
    g.lock.lock()
    defer { g.lock.unlock() }

    let active = touches.filter { isOnSurface($0.state) }
    let previousCount = g.activeCount
    g.activeCount = active.count

    if active.isEmpty {
        g.lastZeroFrameArrival = arrival
        if g.claimed && !g.quiet { print("release (lifted), dropped \(g.droppedThisClaim) events") }
        if g.pending && !g.claimed {
            g.pendingAbandoned += 1
            if g.clickMode { g.clickTouches += 1 }
            if !g.quiet { print(g.clickMode ? "click passed" : "no claim (lifted before moving along the edge)") }
        }
        setClaimed(g, false)
        g.pending = false
        g.holding = false
        g.clickMode = false
        g.disqualified = false
        g.origins.removeAll()
        g.step = -1
        return
    }

    if previousCount == 0 {
        g.touchDowns += 1
        g.touchDownArrival = arrival
        g.awaitingFirstEvent = true
        if g.lastStrayEventArrival > g.lastZeroFrameArrival { g.eventsBeforeTouchDown += 1 }
    }
    for t in active where g.origins[t.pathIndex] == nil {
        g.origins[t.pathIndex] = (t.normalized.position.x, t.normalized.position.y)
    }
    let ids = Set(active.map(\.pathIndex))
    g.origins = g.origins.filter { ids.contains($0.key) }

    if active.count > 1 {
        if g.claimed {
            g.revokedClaims += 1
            g.droppedInRevokedClaims += g.droppedThisClaim
            if !g.quiet { print("release (second finger), had dropped \(g.droppedThisClaim) events") }
        }
        setClaimed(g, false)
        g.pending = false
        g.holding = false
        g.disqualified = true
        return
    }

    let touch = active[0]
    if g.palmMM > 0 && touch.majorAxis > g.palmMM && !g.claimed {
        if !g.disqualified {
            g.palmsIgnored += 1
            if !g.quiet { print(String(format: "ignored palm (major axis %.1f mm)", touch.majorAxis)) }
        }
        g.disqualified = true
        g.pending = false
        g.holding = false
        return
    }

    let origin = g.origins[touch.pathIndex] ?? (touch.normalized.position.x, touch.normalized.position.y)
    let threshold = g.edgeMM.map { 1 - $0 / g.widthMM } ?? (1 - g.edge)
    if !g.claimed && !g.disqualified && origin.x >= threshold {
        if g.claimAfterMM <= 0 {
            claim(g, location: cursorLocation(), arrival: arrival, originX: origin.x)
        } else {
            if !g.pending {
                g.pending = true
                g.pendingStart = arrival
                g.pendingCursor = cursorLocation()
                g.holding = g.hold == .hybrid
                if g.cue { DispatchQueue.main.async { NSSound(named: "Tink")?.play() } }
                if !g.quiet { print("edge touch") }
            }
            let along = abs(touch.normalized.position.y - origin.y) * g.heightMM
            let away = (origin.x - touch.normalized.position.x) * g.widthMM
            if g.clickMode {
                // a click: never becomes a slider
            } else if g.hold == .hybrid && away >= g.releaseMM && away > along {
                g.holding = false
                g.disqualified = true
                g.releasedAway += 1
                g.holdBeforeRelease.append(ms(Int64(arrival) - Int64(g.pendingStart)))
                if !g.quiet { print(String(format: "released: moving away from the edge after %.0f ms", g.holdBeforeRelease.last!)) }
            } else if along >= g.claimAfterMM && ms(Int64(arrival) - Int64(g.pendingStart)) >= g.windowMs && !g.buttonDown {
                claim(g, location: g.pendingCursor, arrival: arrival, originX: origin.x)
            }
        }
    }
    guard g.claimed else { return }

    let y = min(max(touch.normalized.position.y, 0), 0.9999)
    let step = Int(y * Float(g.steps))
    if step != g.step {
        if g.step >= 0, let actuator = g.actuator {
            let atEnd = step == 0 || step == g.steps - 1
            let id = atEnd ? (g.stopID ?? g.tickID) : g.tickID
            _ = mt_actuator_actuate(actuator, id, 0, 0, 0)
        }
        g.step = step
        if !g.quiet && !g.noBars {
            let bar = String(repeating: "█", count: step + 1) + String(repeating: "░", count: g.steps - step - 1)
            print("  \(bar) \(step + 1)/\(g.steps)")
        }
    }
}

let gateCallback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        print("event tap was disabled (\(type == .tapDisabledByTimeout ? "timeout" : "user input")), re-enabling")
        if let tap = gateTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    let start = nowNanos()
    let raw = Int64(type.rawValue)
    let g = gate
    g.lock.lock()
    if g.awaitingFirstEvent && movementTypes.contains(raw) {
        g.firstEventDelays.append(ms(Int64(start) - Int64(g.touchDownArrival)))
        g.awaitingFirstEvent = false
    }
    if !g.claimed && g.activeCount == 0 && pointerTypes.contains(raw) {
        g.strayEvents += 1
        g.lastStrayEventArrival = start
    }
    var drop = g.claimed
    switch raw {
    case 1, 3, 25: // button down
        if !g.claimed {
            g.buttonDown = true
            if g.pending { g.clickMode = true; g.holding = false }
        }
    case 2, 4, 26: // button up: never drop one whose down passed
        if g.buttonDown { drop = false; g.buttonDown = false }
    default:
        break
    }
    if !drop && g.holding && pointerTypes.contains(raw) { drop = true }
    if drop {
        g.dropped[raw, default: 0] += 1
        g.droppedThisClaim += 1
        if (g.hold == .warp || g.hold == .hybrid) && pointerTypes.contains(raw) {
            CGWarpMouseCursorPosition(g.claimed ? g.claimLocation : g.pendingCursor)
            _ = CGAssociateMouseAndMouseCursorPosition(1) // cancels the post-warp suppression interval
        }
    } else {
        g.passed[raw, default: 0] += 1
    }
    g.tapCost.append(ms(Int64(nowNanos() - start)))
    g.lock.unlock()
    return drop ? nil : Unmanaged.passUnretained(event)
}

func commandGate() {
    let devices = selectedDevices()
    gate.edge = Float(doubleOption("--edge", 0.08))
    gate.steps = intOption("--steps", 16)
    gate.tickID = Int32(intOption("--tick", 6))
    gate.quiet = flag("--quiet")
    gate.noBars = flag("--no-bars")
    gate.cue = flag("--cue")
    let duration = doubleOption("--seconds", 60)
    gate.hold = option("--hold").flatMap(PointerHold.init(rawValue:)) ?? .drop
    gate.edgeMM = option("--edge-mm").flatMap(Float.init)
    gate.palmMM = Float(doubleOption("--palm-mm", 0))
    gate.claimAfterMM = Float(doubleOption("--claim-after-mm", 0))
    gate.windowMs = doubleOption("--window-ms", 30)
    gate.releaseMM = Float(doubleOption("--release-mm", 3))
    gate.stopID = option("--stop").flatMap(Int32.init)
    if let device = devices.first(where: \.builtIn) ?? devices.first {
        gate.widthMM = Float(device.width) / 100
        gate.heightMM = Float(device.height) / 100
    }
    let tapLocation: CGEventTapLocation = option("--tap") == "hid" ? .cghidEventTap : .cgSessionEventTap
    print("pointer hold: \(gate.hold.rawValue), tap: \(tapLocation == .cghidEventTap ? "hid" : "session"), "
        + "edge: \(gate.edgeMM.map { "\($0) mm" } ?? "\(gate.edge)"), palm filter: \(gate.palmMM) mm, "
        + "claim after: \(gate.claimAfterMM) mm / \(gate.windowMs) ms, tick id \(gate.tickID), stop id \(gate.stopID.map(String.init) ?? "-")")

    if !flag("--no-haptic"), let device = devices.first(where: \.builtIn) ?? devices.first,
       let actuator = mt_actuator_create(device.id) {
        let status = mt_actuator_open(actuator)
        if status == 0 { gate.actuator = actuator } else { print("actuator open failed (\(status)), no haptics") }
    }

    var mask: CGEventMask = 0
    for type in eventNames.keys { mask |= 1 << CGEventMask(type) }
    guard let tap = CGEvent.tapCreate(tap: tapLocation, place: .headInsertEventTap, options: .defaultTap,
                                      eventsOfInterest: mask, callback: gateCallback, userInfo: nil) else {
        fatal("could not create the event tap. Grant this terminal Accessibility (\"Device Control\") in System Settings, then retry. `tapspike permissions` shows the status.")
    }
    gateTap = tap
    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)

    print(String(format: "gate on for %.0f s (Ctrl+C stops). Right edge strip: x >= %.3f. Slide there: the pointer should not move.", duration,
                 gate.edgeMM.map { 1 - $0 / gate.widthMM } ?? (1 - gate.edge)))
    startFrames(devices) { device, touches, _, _, arrival in
        gateFrame(device: device, touches: touches, arrival: arrival)
    }
    runLoop(seconds: duration)
    stopFrames(devices)
    CGEvent.tapEnable(tap: tap, enable: false)
    _ = CGAssociateMouseAndMouseCursorPosition(1) // never leave the pointer decoupled
    if gate.hold == .hide && gate.claimed { CGDisplayShowCursor(CGMainDisplayID()) }
    if let actuator = gate.actuator { _ = mt_actuator_close(actuator) }

    gate.lock.lock()
    defer { gate.lock.unlock() }
    func counts(_ d: [Int64: Int]) -> String {
        d.sorted { $0.value > $1.value }.map { "\(eventNames[$0.key] ?? "\($0.key)")=\($0.value)" }.joined(separator: " ")
    }
    print("\n--- gate results ---")
    print("touch-downs: \(gate.touchDowns), claims: \(gate.claims), revoked by a second finger: \(gate.revokedClaims) (dropped \(gate.droppedInRevokedClaims) events before revoking)")
    print("first movement event after touch-down frame: \(summary(gate.firstEventDelays))  (positive = frame came first)")
    print("touches whose movement events arrived BEFORE the touch-down frame: \(gate.eventsBeforeTouchDown) (stray movement events with no touch on the pad: \(gate.strayEvents))")
    print("event tap callback cost: \(summary(gate.tapCost))")
    print("claim delay after touch-down: \(summary(gate.claimDelays))")
    print("cursor drift before the claim: \(summary(gate.claimDrift, unit: "pt"))")
    print("touches at the edge that never claimed: \(gate.pendingAbandoned) (of them clicks: \(gate.clickTouches)), palms ignored: \(gate.palmsIgnored)")
    print("released by moving away from the edge: \(gate.releasedAway), held for \(summary(gate.holdBeforeRelease)) before")
    print("dropped: \(counts(gate.dropped))")
    print("passed:  \(counts(gate.passed))")
}

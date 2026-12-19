import CMultitouch
import Foundation

/// The Force Touch actuator of one trackpad, through the private MultitouchSupport.framework.
/// The public NSHapticFeedbackManager is too weak and uniform for detents (spike/SPIKE.md, "Haptics").
public final class Actuator: @unchecked Sendable {
    /// Waveforms that exist on a MacBook trackpad (ids 1–6; 7–14 return kIOReturnNotFound).
    public enum Pattern: Int32, Sendable {
        /// A step of a slider (spike round 3: distinguishable from the end stop, strong enough).
        case tick = 4
        /// The limit of a slider, or a confirmed tap.
        case endStop = 1
    }

    private let ref: UnsafeMutableRawPointer
    private let lock = NSLock()

    /// Opens the actuator of the trackpad with this multitouch id; nil if it has none.
    public init?(trackpadID: UInt64) {
        guard mt_load() >= 0, let ref = mt_actuator_create(trackpadID), mt_actuator_open(ref) == 0 else { return nil }
        self.ref = ref
    }

    deinit { _ = mt_actuator_close(ref) }

    /// Plays a waveform. `strength` is the actuator's second argument: 0 and 1 are the default,
    /// 2 and more are stronger (blind-checked in spike round 4).
    @discardableResult
    public func play(_ pattern: Pattern, strength: Float = 0) -> Bool {
        lock.withLock { mt_actuator_actuate(ref, pattern.rawValue, 0, strength, 0) == 0 }
    }
}

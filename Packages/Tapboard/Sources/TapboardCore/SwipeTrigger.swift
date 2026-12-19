/// A swipe along an edge that fires once per gesture, as soon as the finger has travelled
/// `distanceMM` in one direction (previous/next track on the bottom edge). Firing while the finger
/// is still down, not on lift, so the haptic tick and the action come together.
public struct SwipeTrigger: Hashable, Sendable {
    public enum Direction: Hashable, Sendable {
        /// Towards smaller `alongMM`: left on the top and bottom edges, down on the sides.
        case backward
        case forward
    }

    public let distanceMM: Double
    private var startMM: Double?
    private var fired = false

    public init(distanceMM: Double = 10) {
        self.distanceMM = distanceMM
    }

    /// Feeds the finger's position along the edge; returns a direction once per gesture.
    public mutating func move(toAlongMM along: Double) -> Direction? {
        guard let start = startMM else {
            startMM = along
            return nil
        }
        guard !fired, abs(along - start) >= distanceMM else { return nil }
        fired = true
        return along > start ? .forward : .backward
    }

    public mutating func endGesture() {
        startMM = nil
        fired = false
    }
}

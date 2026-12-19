/// Removes palms before any gesture logic sees a frame. Judges the contact's width (minor axis):
/// fingertips stay narrow even when a fast swipe smears them long, palms are wide (spike traces:
/// fingers ≤ 8.9 mm wide, palms ≥ 10.5 mm; Kinara measured the same). A contact judged a palm stays
/// one until it lifts, because a palm lands edge-first and spreads.
public struct PalmFilter: Sendable {
    public var maxFingerWidthMM: Double
    private var palms: Set<Int32> = []

    public init(maxFingerWidthMM: Double = 10) {
        self.maxFingerWidthMM = maxFingerWidthMM
    }

    /// The contacts on the surface that are fingers. Updates which ids are palms.
    public mutating func fingers(in frame: TouchFrame) -> [Touch] {
        let onSurface = frame.touches.filter(\.state.isOnSurface)
        let present = Set(onSurface.map(\.id))
        palms.formIntersection(present)
        for t in onSurface where t.minorAxisMM > maxFingerWidthMM { palms.insert(t.id) }
        return onSurface.filter { !palms.contains($0.id) }
    }

    public func isPalm(_ id: Int32) -> Bool { palms.contains(id) }
}

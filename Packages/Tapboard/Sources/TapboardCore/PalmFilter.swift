/// Removes palms before any gesture logic sees a frame. Judges the contact's width (minor axis):
/// fingertips stay narrow even when a fast swipe smears them long, palms are wide (spike traces:
/// fingers ≤ 8.9 mm wide, palms ≥ 10.5 mm; Kinara measured the same). A contact judged a palm stays
/// one until it lifts, because a palm lands edge-first and spreads.
///
/// A palm that only grazes the edge is as narrow as a finger (6.3 mm and up), but it lands long: a
/// fingertip that touches this lightly touches with its tip only (spike round 6). So a contact that
/// lands lightly and longer than `maxLightLandingMM` is a palm too, or a little longer still if it
/// lands firmly. Only the landing counts, as a
/// fast slide smears a finger long later on.
public struct PalmFilter: Sendable {
    public var maxFingerWidthMM: Double
    /// The longest light landing that is still a finger; nil leaves the rule out. Meant for edges:
    /// in the middle of the pad, fingers of a fast multi-finger swipe land as long as a palm.
    public var maxLightLandingMM: Double?
    /// Below this density a contact touches lightly (grazing palms: 0.47–0.63).
    public static let lightDensity = 0.65
    /// A firmer landing may be this much longer: a flat, pressed finger lands up to 10.2 mm long,
    /// firmer palms ≥ 11.8 mm.
    public static let firmLandingExtraMM = 1.5
    private var palms: Set<Int32> = []
    private var known: Set<Int32> = []

    public init(maxFingerWidthMM: Double = 10, maxLightLandingMM: Double? = nil) {
        self.maxFingerWidthMM = maxFingerWidthMM
        self.maxLightLandingMM = maxLightLandingMM
    }

    /// The contacts on the surface that are fingers. Updates which ids are palms.
    public mutating func fingers(in frame: TouchFrame) -> [Touch] {
        let onSurface = frame.touches.filter(\.state.isOnSurface)
        let present = Set(onSurface.map(\.id))
        palms.formIntersection(present)
        for t in onSurface where t.minorAxisMM > maxFingerWidthMM || (!known.contains(t.id) && landsLikePalm(t)) {
            palms.insert(t.id)
        }
        known = present
        return onSurface.filter { !palms.contains($0.id) }
    }

    public func isPalm(_ id: Int32) -> Bool { palms.contains(id) }

    /// A density of 0 means the frame carries none.
    private func landsLikePalm(_ t: Touch) -> Bool {
        guard let maxLightLandingMM, t.density > 0 else { return false }
        return t.majorAxisMM > maxLightLandingMM + (t.density < Self.lightDensity ? 0 : Self.firmLandingExtraMM)
    }
}

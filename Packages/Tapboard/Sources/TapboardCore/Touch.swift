/// A point in normalized trackpad coordinates: 0…1 on both axes, origin bottom-left
/// (spike/SPIKE.md, "Multitouch frames").
public struct Point: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// The state a multitouch frame reports for a contact.
public enum TouchState: Int32, Sendable {
    case notTracking = 0
    case startInRange = 1
    case hoverInRange = 2
    case makeTouch = 3
    case touching = 4
    case breakTouch = 5
    case lingerInRange = 6
    case outOfRange = 7

    /// The contact is on the surface (makeTouch, touching, breakTouch).
    public var isOnSurface: Bool { (3...5).contains(rawValue) }
}

/// One contact in a frame.
public struct Touch: Hashable, Sendable {
    /// Stable for the lifetime of the contact.
    public var id: Int32
    public var state: TouchState
    public var position: Point
    public var velocity: Point
    /// The contact ellipse in millimetres. The minor axis (width) separates palms from fingers.
    public var majorAxisMM: Double
    public var minorAxisMM: Double
    /// Contact size and density as the sensor reports them (pressure proxies, not force).
    public var size: Double
    public var density: Double

    public init(id: Int32, state: TouchState, position: Point, velocity: Point = Point(x: 0, y: 0),
                majorAxisMM: Double, minorAxisMM: Double, size: Double = 0, density: Double = 0) {
        self.id = id
        self.state = state
        self.position = position
        self.velocity = velocity
        self.majorAxisMM = majorAxisMM
        self.minorAxisMM = minorAxisMM
        self.size = size
        self.density = density
    }
}

/// All contacts of one trackpad at one moment. Frames arrive about every 8 ms.
public struct TouchFrame: Sendable {
    /// Seconds, from the frame itself (monotonic).
    public var timestamp: Double
    /// The trackpad's multitouch id.
    public var deviceID: UInt64
    public var touches: [Touch]

    public init(timestamp: Double, deviceID: UInt64, touches: [Touch]) {
        self.timestamp = timestamp
        self.deviceID = deviceID
        self.touches = touches
    }
}

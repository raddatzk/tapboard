/// The physical size of a trackpad. Distances are measured in millimetres, not as fractions:
/// 8 % of the height is too narrow for the top and bottom strips (spike/SPIKE.md).
public struct Surface: Hashable, Sendable {
    public var widthMM: Double
    public var heightMM: Double

    public init(widthMM: Double, heightMM: Double) {
        self.widthMM = widthMM
        self.heightMM = heightMM
    }

    /// Distance of a point from an edge.
    public func distanceMM(_ p: Point, from edge: Edge) -> Double {
        switch edge {
        case .left: p.x * widthMM
        case .right: (1 - p.x) * widthMM
        case .bottom: p.y * heightMM
        case .top: (1 - p.y) * heightMM
        }
    }

    /// Position along an edge: left→right for top and bottom, bottom→top for left and right.
    public func alongMM(_ p: Point, on edge: Edge) -> Double {
        switch edge {
        case .left, .right: p.y * heightMM
        case .top, .bottom: p.x * widthMM
        }
    }

    /// How far a contact has moved away from an edge since `origin` (negative: towards it).
    public func awayMM(from origin: Point, to p: Point, edge: Edge) -> Double {
        distanceMM(p, from: edge) - distanceMM(origin, from: edge)
    }

    /// How far a contact has moved along an edge since `origin`, in either direction.
    public func movedAlongMM(from origin: Point, to p: Point, edge: Edge) -> Double {
        abs(alongMM(p, on: edge) - alongMM(origin, on: edge))
    }

    /// The half of an edge a point lies in.
    public func half(_ p: Point, on edge: Edge) -> EdgeHalf {
        alongMM(p, on: edge) < length(of: edge) / 2 ? .lower : .upper
    }

    public func length(of edge: Edge) -> Double {
        switch edge {
        case .left, .right: heightMM
        case .top, .bottom: widthMM
        }
    }
}

public enum Edge: String, CaseIterable, Hashable, Sendable, Codable, CodingKeyRepresentable {
    case left, right, top, bottom
}

public enum Corner: String, CaseIterable, Hashable, Sendable, Codable, CodingKeyRepresentable {
    case topLeft, topRight, bottomLeft, bottomRight

    /// The two edges that meet in this corner.
    public var edges: (Edge, Edge) {
        switch self {
        case .topLeft: (.top, .left)
        case .topRight: (.top, .right)
        case .bottomLeft: (.bottom, .left)
        case .bottomRight: (.bottom, .right)
        }
    }
}

extension Surface {
    /// Distance between two points in mm.
    public func distanceMM(from a: Point, to b: Point) -> Double {
        ((b.x - a.x) * widthMM).hypot((b.y - a.y) * heightMM)
    }

    /// Whether a point lies in the square of side `sizeMM` in a corner.
    public func isInCorner(_ p: Point, _ corner: Corner, sizeMM: Double) -> Bool {
        let (a, b) = corner.edges
        return distanceMM(p, from: a) <= sizeMM && distanceMM(p, from: b) <= sizeMM
    }
}

private extension Double {
    func hypot(_ other: Double) -> Double { (self * self + other * other).squareRoot() }
}

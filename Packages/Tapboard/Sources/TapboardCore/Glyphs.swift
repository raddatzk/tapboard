import Foundation

/// Letters drawn with one finger while Fn is held (CONCEPT.md "Corners, taps and patterns":
/// glyphs). A small template matcher in the style of the $1 unistroke recognizer, without its
/// rotation search: a letter's orientation matters. Only the letters a layout uses compete, which
/// keeps look-alikes (C and K, U and V) apart unless both are set. Experimental: the templates are
/// drawn by hand, not recorded.
public enum Glyphs {
    /// One stroke per letter, in a unit box with y up, in the direction people usually draw it.
    public static let templates: [String: [Point]] = {
        var t: [String: [Point]] = [:]
        t["A"] = line([(0, 0), (0.5, 1), (1, 0)])
        t["B"] = line([(0, 0), (0, 1)]) + arc(cx: 0, cy: 0.75, r: 0.25, xScale: 2.6, from: 90, to: -90)
            + arc(cx: 0, cy: 0.25, r: 0.25, xScale: 3, from: 90, to: -90)
        t["C"] = arc(cx: 0.5, cy: 0.5, r: 0.5, from: 50, to: 310)
        t["D"] = line([(0, 0), (0, 1)]) + arc(cx: 0, cy: 0.5, r: 0.5, xScale: 1.6, from: 90, to: -90)
        t["E"] = arc(cx: 0.5, cy: 0.75, r: 0.25, xScale: 2, from: 20, to: 270)
            + arc(cx: 0.5, cy: 0.25, r: 0.25, xScale: 2, from: 90, to: 340)
        t["F"] = line([(1, 1), (0, 1), (0, 0)])
        t["G"] = arc(cx: 0.5, cy: 0.5, r: 0.5, from: 50, to: 360) + line([(1, 0.5), (0.55, 0.5)])
        t["H"] = line([(0, 1), (0, 0)]) + arc(cx: 0.5, cy: 0.35, r: 0.5, yScale: 0.6, from: 180, to: 0) + line([(1, 0.35), (1, 0)])
        t["I"] = line([(0.5, 1), (0.5, 0)])
        t["J"] = line([(1, 1), (1, 0.3)]) + arc(cx: 0.5, cy: 0.3, r: 0.5, yScale: 0.6, from: 0, to: -180)
        t["K"] = line([(1, 1), (0, 0.5), (1, 0)])
        t["L"] = line([(0, 1), (0, 0), (0.8, 0)])
        t["M"] = line([(0, 0), (0.2, 1), (0.5, 0.3), (0.8, 1), (1, 0)])
        t["N"] = line([(0, 0), (0, 1), (1, 0), (1, 1)])
        t["O"] = arc(cx: 0.5, cy: 0.5, r: 0.5, from: 90, to: 450)
        t["P"] = line([(0, 0), (0, 1)]) + arc(cx: 0, cy: 0.75, r: 0.25, xScale: 3, from: 90, to: -90)
        t["Q"] = arc(cx: 0.5, cy: 0.5, r: 0.5, from: 90, to: 430) + line([(0.85, 0.15), (1.1, -0.1)])
        t["R"] = line([(0, 0), (0, 1)]) + arc(cx: 0, cy: 0.75, r: 0.25, xScale: 3, from: 90, to: -90) + line([(0, 0.5), (0.9, 0)])
        t["S"] = arc(cx: 0.5, cy: 0.75, r: 0.25, xScale: 2, from: 10, to: 270) + arc(cx: 0.5, cy: 0.25, r: 0.25, xScale: 2, from: 90, to: -190)
        t["T"] = line([(0, 1), (1, 1), (0.5, 1), (0.5, 0)])
        t["U"] = line([(0, 1), (0, 0.4)]) + arc(cx: 0.5, cy: 0.4, r: 0.5, yScale: 0.8, from: 180, to: 360) + line([(1, 0.4), (1, 1)])
        t["V"] = line([(0, 1), (0.5, 0), (1, 1)])
        t["W"] = line([(0, 1), (0.25, 0), (0.5, 0.7), (0.75, 0), (1, 1)])
        t["X"] = line([(0, 1), (1, 0), (1, 1), (0, 0)])
        t["Y"] = line([(0, 1), (0.5, 0.5), (1, 1), (0.5, 0.5), (0.5, 0)])
        t["Z"] = line([(0, 1), (1, 1), (0, 0), (1, 0)])
        return t
    }()

    static let resampled = 48

    /// The best letter among `letters` for a stroke (points in millimetres or any uniform unit),
    /// with its score 0…1; nil below `threshold` or for a stroke too short to be a letter.
    public static func recognize(_ stroke: [Point], among letters: Set<String>, threshold: Double = 0.78) -> (String, Double)? {
        guard pathLength(stroke) > 0, let candidate = normalize(stroke) else { return nil }
        var best: (String, Double)?
        for letter in letters.sorted() {
            guard let template = templates[letter.uppercased()], let shape = normalize(template) else { continue }
            let score = 1 - distance(candidate, shape) / (0.5 * 2.0.squareRoot())
            if score > (best?.1 ?? -1) { best = (letter, score) }
        }
        guard let best, best.1 >= threshold else { return nil }
        return best
    }

    // MARK: - Geometry

    static func line(_ points: [(Double, Double)]) -> [Point] {
        points.map { Point(x: $0.0, y: $0.1) }
    }

    /// Points on an ellipse arc, angles in degrees, counterclockwise when `to` > `from`.
    static func arc(cx: Double, cy: Double, r: Double, xScale: Double = 1, yScale: Double = 1, from: Double, to: Double) -> [Point] {
        let steps = 16
        return (0...steps).map { i in
            let a = (from + (to - from) * Double(i) / Double(steps)) * .pi / 180
            return Point(x: cx + r * xScale * cos(a), y: cy + r * yScale * sin(a))
        }
    }

    static func pathLength(_ points: [Point]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Below this ratio of short to long side a stroke is a line (I, a dash): it keeps its aspect.
    static let lineRatio = 0.3

    /// Resampled to evenly spaced points, centred, and scaled to a unit box: each side on its own,
    /// so a narrow or wide letter matches its template (people draw S and C narrower than the
    /// templates); a line keeps its aspect, or it would blow up into a box (the $1 recognizer's
    /// 1D rule).
    static func normalize(_ points: [Point]) -> [Point]? {
        let total = pathLength(points)
        guard total > 0 else { return nil }
        let step = total / Double(resampled - 1)
        var result = [points[0]]
        var carried = 0.0
        var previous = points[0]
        for point in points.dropFirst() {
            var segment = hypot(point.x - previous.x, point.y - previous.y)
            var start = previous
            while carried + segment >= step, segment > 0 {
                let t = (step - carried) / segment
                let next = Point(x: start.x + t * (point.x - start.x), y: start.y + t * (point.y - start.y))
                result.append(next)
                segment -= step - carried
                start = next
                carried = 0
            }
            carried += segment
            previous = point
        }
        while result.count < resampled { result.append(points[points.count - 1]) }
        result = Array(result.prefix(resampled))
        let xs = result.map(\.x), ys = result.map(\.y)
        let width = xs.max()! - xs.min()!, height = ys.max()! - ys.min()!
        let size = max(width, height)
        guard size > 0 else { return nil }
        let isLine = min(width, height) / size < lineRatio
        let sx = isLine ? size : width, sy = isLine ? size : height
        let cx = xs.reduce(0, +) / Double(xs.count), cy = ys.reduce(0, +) / Double(ys.count)
        return result.map { Point(x: ($0.x - cx) / sx, y: ($0.y - cy) / sy) }
    }

    static func distance(_ a: [Point], _ b: [Point]) -> Double {
        zip(a, b).reduce(0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) } / Double(min(a.count, b.count))
    }
}

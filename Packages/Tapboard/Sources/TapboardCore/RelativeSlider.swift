/// A slider that changes a value relative to where it was, like a knob: touching the edge anywhere
/// starts from the current value, and moving `spanMM` along the edge covers the whole range.
/// Quantized into `steps`; each new step is a haptic tick, reaching 0 or 1 an end stop.
public struct RelativeSlider: Hashable, Sendable {
    public enum Feedback: Hashable, Sendable {
        case tick, endStop
    }

    public private(set) var value: Double
    public let steps: Int
    public let spanMM: Double
    private var lastAlongMM: Double?

    public init(value: Double, steps: Int = 16, spanMM: Double = 60) {
        self.value = min(max(value, 0), 1)
        self.steps = max(1, steps)
        self.spanMM = spanMM
    }

    /// The value rounded to a step.
    public var steppedValue: Double { Double(step) / Double(steps) }
    public var step: Int { Int((value * Double(steps)).rounded()) }

    /// Feeds the finger's position along the edge; returns feedback when the step changed.
    public mutating func move(toAlongMM along: Double) -> Feedback? {
        defer { lastAlongMM = along }
        guard let last = lastAlongMM else { return nil }
        let before = step
        value = min(max(value + (along - last) / spanMM, 0), 1)
        guard step != before else { return nil }
        return step == 0 || step == steps ? .endStop : .tick
    }

    /// Call when the finger lifts, so the next touch starts fresh from the current value.
    public mutating func endGesture() { lastAlongMM = nil }
}

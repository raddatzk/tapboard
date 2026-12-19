/// Scrubbing along an edge through a list (the clipboard history, the front app's windows) with a
/// way out: the first position is "nothing" — the list starts there, and sliding back to it lets go
/// of every item, so lifting the finger pastes or raises nothing. The items follow, newest first.
public struct HistoryScrub: Equatable, Sendable {
    /// How many items follow "nothing".
    public let count: Int
    /// 0 is "nothing", 1…count the items.
    public private(set) var position = 0

    public init(count: Int) {
        self.count = count
    }

    /// The chosen item's index, or nil for "nothing".
    public var chosen: Int? { position == 0 ? nil : position - 1 }

    /// Moves by detents, stopping at both ends. Returns false when it couldn't move (an end stop).
    public mutating func move(by steps: Int) -> Bool {
        let next = min(max(position + steps, 0), count)
        guard next != position else { return false }
        position = next
        return true
    }
}

/// A grid of buttons covering a dedicated trackpad (CONCEPT.md "Dedicated surface"). Row 0 is at
/// the top, the side away from you.
public struct Grid: Hashable, Sendable {
    public var columns: Int
    public var rows: Int
    /// `cells[row][column]`; nil: an empty cell.
    public var cells: [[Action?]]
    /// Faders and XY pads; they cover the cells under them.
    public var controls: [GridControl]
    /// Shown when switching pages.
    public var name: String?

    public init(columns: Int, rows: Int, cells: [[Action?]], controls: [GridControl] = [], name: String? = nil) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        self.cells = cells
        self.controls = controls
        self.name = name
    }

    /// The control covering a cell.
    public func control(row: Int, column: Int) -> Int? {
        controls.firstIndex { $0.contains(row: row, column: column) }
    }

    /// Where a point lies inside a control, 0…1 on both axes (y up, like the sensor).
    public func position(_ p: Point, in control: GridControl) -> Point {
        let x0 = Double(control.column) / Double(columns), x1 = Double(control.column + control.width) / Double(columns)
        let yTop = 1 - Double(control.row) / Double(rows), yBottom = 1 - Double(control.row + control.height) / Double(rows)
        func unit(_ v: Double) -> Double { min(1, max(0, v)) }
        return Point(x: unit((p.x - x0) / (x1 - x0)), y: unit((p.y - yBottom) / (yTop - yBottom)))
    }

    public func action(row: Int, column: Int) -> Action? {
        guard cells.indices.contains(row), cells[row].indices.contains(column) else { return nil }
        return cells[row][column]
    }

    /// The cell under a point (normalized, origin bottom-left like the sensor).
    public func cell(at p: Point) -> (row: Int, column: Int) {
        let column = min(columns - 1, max(0, Int(p.x * Double(columns))))
        let row = min(rows - 1, max(0, Int((1 - p.y) * Double(rows))))
        return (row, column)
    }

    /// The number block a MacBook lacks (CONCEPT.md, idea of 18 Dec 2026): 4 × 5, keypad key codes.
    public static let numpad: Grid = {
        func k(_ key: String) -> Action? { KeyCombo(key).map(Action.key) }
        return Grid(columns: 4, rows: 5, cells: [
            [k("delete"), k("kp/"), k("kp*"), k("kp-")],
            [k("kp7"), k("kp8"), k("kp9"), k("kp+")],
            [k("kp4"), k("kp5"), k("kp6"), k("kp+")],
            [k("kp1"), k("kp2"), k("kp3"), k("kpenter")],
            [k("kp0"), k("kp0"), k("kp."), k("kpenter")],
        ])
    }()
}

/// A fader or XY pad on a dedicated trackpad (CONCEPT.md "Dedicated surface"). It covers a rectangle
/// of cells; a finger anywhere on it sets the value directly, like a real fader.
public struct GridControl: Hashable, Sendable {
    /// What a control's axis drives.
    public enum Output: Hashable, Sendable {
        case level(Level)
        /// A MIDI control change, 0–127.
        case midi(controller: Int, channel: Int)
    }

    public enum Kind: Hashable, Sendable {
        /// Along its longer side.
        case fader(Output)
        case xy(x: Output, y: Output)
    }

    public var kind: Kind
    public var column: Int
    public var row: Int
    public var width: Int
    public var height: Int
    public var name: String?

    public init(_ kind: Kind, column: Int, row: Int, width: Int = 1, height: Int = 1, name: String? = nil) {
        self.kind = kind
        self.column = max(0, column)
        self.row = max(0, row)
        self.width = max(1, width)
        self.height = max(1, height)
        self.name = name
    }

    public func contains(row r: Int, column c: Int) -> Bool {
        (column..<column + width).contains(c) && (row..<row + height).contains(r)
    }

    /// A fader is horizontal when it is wider than tall.
    public var isHorizontal: Bool { width > height }

    /// The fader's value for a position inside it (see `Grid.position`).
    public func faderValue(at p: Point) -> Double { isHorizontal ? p.x : p.y }
}

public enum GridEvent: Hashable, Sendable {
    /// The first finger touched the pad: keep the pointer still until `allLifted`.
    case touched
    /// A button was pressed.
    case press(row: Int, column: Int)
    /// A finger resting on a button repeats it, like a held key.
    case repeatPress(row: Int, column: Int)
    /// A finger on a control (index into `Grid.controls`) is at `position` inside it (0…1, y up).
    /// Sent at the touch-down too, so MIDI learn sees the control at once.
    case control(Int, position: Point)
    case controlEnded(Int)
    /// Two fingers swiped sideways: switch pages (+1: next, the fingers moved left).
    case page(Int)
    case allLifted
}

/// Turns touches on a dedicated trackpad into button presses. Every finger counts on its own, so
/// fast typing with overlapping fingers (rollover) works; palms are ignored. A press fires when
/// the finger lifts, unless it moved off its button; a finger that rests fires and then repeats.
public struct GridRecognizer: Sendable {
    public struct Config: Hashable, Sendable {
        public var maxMoveMM: Double = 4
        public var repeatDelay: Double = 0.5
        public var repeatInterval: Double = 0.1
        public var maxFingerWidthMM: Double = 10
        /// Two fingers moving this far sideways together switch the page.
        public var pageSwipeMM: Double = 15
        public init() {}
    }

    public var grid: Grid
    public let surface: Surface
    public let config: Config
    private var palmFilter: PalmFilter
    private var fingers: [Int32: FingerState] = [:]
    private var anyDown = false
    /// A page swipe happened: nothing else until every finger lifted.
    private var swiped = false

    private struct FingerState: Sendable {
        let origin: Point
        let start: Double
        let cell: (row: Int, column: Int)
        /// The control under the finger's touch-down: it drives that control and presses nothing.
        let control: Int?
        var position: Point
        var cancelled = false
        var fired = false
        var lastRepeat: Double?
    }

    public init(grid: Grid, surface: Surface, config: Config = Config()) {
        self.grid = grid
        self.surface = surface
        self.config = config
        palmFilter = PalmFilter(maxFingerWidthMM: config.maxFingerWidthMM)
    }

    public mutating func process(_ frame: TouchFrame) -> [GridEvent] {
        let current = palmFilter.fingers(in: frame)
        var events: [GridEvent] = []
        if !anyDown, !current.isEmpty || frame.touches.contains(where: \.state.isOnSurface) {
            anyDown = true
            events.append(.touched)
        }
        let ids = Set(current.map(\.id))
        // Lifted fingers press their button, unless they moved off it or already fired by resting.
        for (id, state) in fingers.sorted(by: { $0.key < $1.key }) where !ids.contains(id) {
            fingers[id] = nil
            if let control = state.control {
                events.append(.controlEnded(control))
            } else if !state.cancelled, !state.fired, !swiped, !palmFilter.isPalm(id) {
                events.append(.press(row: state.cell.row, column: state.cell.column))
            }
        }
        for finger in current {
            guard var state = fingers[finger.id] else {
                let cell = grid.cell(at: finger.position)
                let control = swiped ? nil : grid.control(row: cell.row, column: cell.column)
                fingers[finger.id] = FingerState(origin: finger.position, start: frame.timestamp, cell: cell,
                                                 control: control, position: finger.position, cancelled: swiped)
                if let control {
                    events.append(.control(control, position: grid.position(finger.position, in: grid.controls[control])))
                }
                continue
            }
            if let control = state.control {
                if finger.position != state.position {
                    state.position = finger.position
                    events.append(.control(control, position: grid.position(finger.position, in: grid.controls[control])))
                }
                fingers[finger.id] = state
                continue
            }
            state.position = finger.position
            if surface.distanceMM(from: state.origin, to: finger.position) > config.maxMoveMM { state.cancelled = true }
            if !state.cancelled, frame.timestamp - state.start >= config.repeatDelay {
                if !state.fired {
                    state.fired = true
                    state.lastRepeat = frame.timestamp
                    events.append(.press(row: state.cell.row, column: state.cell.column))
                } else if let last = state.lastRepeat, frame.timestamp - last >= config.repeatInterval {
                    state.lastRepeat = frame.timestamp
                    events.append(.repeatPress(row: state.cell.row, column: state.cell.column))
                }
            }
            fingers[finger.id] = state
        }
        if let direction = pageSwipe() {
            swiped = true
            for id in fingers.keys where fingers[id]?.control == nil { fingers[id]?.cancelled = true }
            events.append(.page(direction))
        }
        if anyDown, !frame.touches.contains(where: \.state.isOnSurface) {
            anyDown = false
            swiped = false
            for (_, state) in fingers.sorted(by: { $0.key < $1.key }) {
                if let control = state.control { events.append(.controlEnded(control)) }
            }
            fingers = [:]
            events.append(.allLifted)
        }
        return events
    }

    /// Exactly two fingers off the controls moved sideways together, far enough: +1 for a move to
    /// the left (the next page comes in from the right), −1 to the right.
    private func pageSwipe() -> Int? {
        guard !swiped else { return nil }
        let free = fingers.values.filter { $0.control == nil }
        guard free.count == 2, fingers.count == 2 else { return nil }
        let moves = free.map { (dx: ($0.position.x - $0.origin.x) * surface.widthMM, dy: ($0.position.y - $0.origin.y) * surface.heightMM) }
        guard moves.allSatisfy({ abs($0.dx) >= config.pageSwipeMM && abs($0.dx) > 2 * abs($0.dy) }),
              (moves[0].dx > 0) == (moves[1].dx > 0) else { return nil }
        return moves[0].dx < 0 ? 1 : -1
    }
}

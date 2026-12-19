import Testing
@testable import TapboardCore

@Suite("Dedicated surface: grid")
struct GridTests {
    let surface = Surface(widthMM: 160, heightMM: 115) // a Magic Trackpad

    /// A finger at a cell's centre of the numpad (row 0 at the top).
    func touch(_ id: Int32, row: Int, column: Int, dx: Double = 0, width: Double = 7) -> Touch {
        let x = (Double(column) + 0.5) / 4 + dx / 160
        let y = 1 - (Double(row) + 0.5) / 5
        return Touch(id: id, state: .touching, position: Point(x: x, y: y), majorAxisMM: width + 1, minorAxisMM: width)
    }

    func frame(_ t: Double, _ touches: [Touch]) -> TouchFrame { TouchFrame(timestamp: t, deviceID: 2, touches: touches) }

    @Test("The numpad has keypad keys where a numpad has them")
    func numpad() {
        let grid = Grid.numpad
        #expect(grid.action(row: 1, column: 0) == .key(KeyCombo("kp7")!))
        #expect(grid.action(row: 4, column: 2) == .key(KeyCombo("kp.")!))
        #expect(KeyCombo("kpenter")?.keyCode == 0x4C)
        #expect(grid.cell(at: Point(x: 0.99, y: 0.01)) == (4, 3))
        #expect(grid.cell(at: Point(x: 0, y: 1)) == (0, 0))
    }

    @Test("A tap presses its button at the lift; the pointer is held from the first touch")
    func tap() {
        var r = GridRecognizer(grid: .numpad, surface: surface)
        #expect(r.process(frame(0, [touch(1, row: 2, column: 1)])) == [.touched])
        #expect(r.process(frame(0.05, [touch(1, row: 2, column: 1)])) == [])
        #expect(r.process(frame(0.06, [])) == [.press(row: 2, column: 1), .allLifted])
    }

    @Test("Overlapping fingers each press their own button (rollover)")
    func rollover() {
        var r = GridRecognizer(grid: .numpad, surface: surface)
        var events = r.process(frame(0, [touch(1, row: 3, column: 0)]))
        events += r.process(frame(0.05, [touch(1, row: 3, column: 0), touch(2, row: 3, column: 1)]))
        events += r.process(frame(0.08, [touch(2, row: 3, column: 1)]))
        events += r.process(frame(0.12, []))
        #expect(events == [.touched, .press(row: 3, column: 0), .press(row: 3, column: 1), .allLifted])
    }

    @Test("A finger that slides off its button presses nothing; a palm presses nothing")
    func rejections() {
        var r = GridRecognizer(grid: .numpad, surface: surface)
        var events = r.process(frame(0, [touch(1, row: 1, column: 1)]))
        events += r.process(frame(0.05, [touch(1, row: 1, column: 1, dx: 10)]))
        events += r.process(frame(0.1, []))
        events += r.process(frame(0.2, [touch(2, row: 4, column: 0, width: 14)]))
        events += r.process(frame(0.3, []))
        #expect(!events.contains { if case .press = $0 { true } else { false } })
    }

    @Test("A resting finger presses once, then repeats like a held key")
    func keyRepeat() {
        var r = GridRecognizer(grid: .numpad, surface: surface)
        var events: [GridEvent] = []
        for t in stride(from: 0.0, through: 0.8, by: 0.008) { events += r.process(frame(t, [touch(1, row: 0, column: 0)])) }
        events += r.process(frame(0.81, []))
        #expect(events.filter { $0 == .press(row: 0, column: 0) }.count == 1)
        // Press at ≈ 0.5 s, then every ≥ 0.1 s on the 8 ms frame grid: 2 or 3 repeats by 0.8 s.
        #expect((2...3).contains(events.filter { $0 == .repeatPress(row: 0, column: 0) }.count))
        #expect(events.last == .allLifted)
    }

    /// A 4 × 2 page: a vertical volume fader in column 3, an XY pad over columns 0–1.
    var mixer: Grid {
        Grid(columns: 4, rows: 2, cells: [[nil, nil, .builtin(.mute), nil], [nil, nil, .builtin(.playPause), nil]], controls: [
            GridControl(.fader(.level(.volume)), column: 3, row: 0, width: 1, height: 2),
            GridControl(.xy(x: .midi(controller: 20, channel: 1), y: .midi(controller: 21, channel: 1)),
                        column: 0, row: 0, width: 2, height: 2),
        ])
    }

    func at(_ id: Int32, x: Double, y: Double) -> Touch {
        Touch(id: id, state: .touching, position: Point(x: x, y: y), majorAxisMM: 8, minorAxisMM: 7)
    }

    @Test("A fader follows the finger from its touch-down, absolute, and ends at the lift")
    func fader() throws {
        var r = GridRecognizer(grid: mixer, surface: surface)
        #expect(r.process(frame(0, [at(1, x: 0.875, y: 0.25)])) == [.touched, .control(0, position: Point(x: 0.5, y: 0.25))])
        let moved = r.process(frame(0.01, [at(1, x: 0.875, y: 0.75)]))
        #expect(moved == [.control(0, position: Point(x: 0.5, y: 0.75))])
        #expect(mixer.controls[0].faderValue(at: Point(x: 0.5, y: 0.75)) == 0.75)
        #expect(r.process(frame(0.02, [])) == [.controlEnded(0), .allLifted])
    }

    @Test("An XY pad reports both axes; a button beside it still presses")
    func xyPad() {
        var r = GridRecognizer(grid: mixer, surface: surface)
        var events = r.process(frame(0, [at(1, x: 0.25, y: 0.5)]))
        #expect(events == [.touched, .control(1, position: Point(x: 0.5, y: 0.5))])
        events = r.process(frame(0.02, [at(1, x: 0.25, y: 0.5), at(2, x: 0.6, y: 0.8)]))
        events += r.process(frame(0.05, [at(1, x: 0.25, y: 0.5)]))
        #expect(events == [.press(row: 0, column: 2)])
    }

    @Test("Two fingers swiping sideways switch the page and press nothing")
    func pageSwipe() {
        var r = GridRecognizer(grid: .numpad, surface: surface)
        var events = r.process(frame(0, [at(1, x: 0.6, y: 0.5), at(2, x: 0.7, y: 0.6)]))
        events += r.process(frame(0.05, [at(1, x: 0.5, y: 0.5), at(2, x: 0.6, y: 0.6)]))
        events += r.process(frame(0.1, [at(1, x: 0.4, y: 0.51), at(2, x: 0.5, y: 0.6)]))
        events += r.process(frame(0.15, [at(1, x: 0.3, y: 0.51), at(2, x: 0.4, y: 0.6)]))
        events += r.process(frame(0.2, []))
        #expect(events == [.touched, .page(1), .allLifted])
    }

    @Test("Two fingers resting are no page swipe")
    func noSwipeWhileResting() {
        var r = GridRecognizer(grid: .numpad, surface: surface)
        var events = r.process(frame(0, [touch(1, row: 3, column: 0), touch(2, row: 3, column: 1)]))
        events += r.process(frame(0.1, []))
        #expect(!events.contains { if case .page = $0 { true } else { false } })
    }
}

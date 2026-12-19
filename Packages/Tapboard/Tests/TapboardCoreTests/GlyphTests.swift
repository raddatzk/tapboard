import Foundation
import Testing
@testable import TapboardCore

@Suite("Glyphs")
struct GlyphTests {
    /// A letter drawn on the pad: the template 30 mm tall, somewhere on the pad, a bit shaky and
    /// unevenly fast (points bunch where the finger slows down).
    func drawn(_ letter: String, seed: Double = 1, wobble: Double = 0.8, squash: Double = 1) -> [Point] {
        let template = Glyphs.templates[letter]!
        var points: [Point] = []
        for (i, p) in template.enumerated() {
            let n = Double(i)
            points.append(Point(x: 40 + p.x * 30 * squash + wobble * sin(n * 1.7 + seed),
                                y: 20 + p.y * 30 + wobble * cos(n * 2.3 + seed)))
        }
        return points
    }

    @Test("Every letter is recognized as itself among all letters")
    func allLetters() {
        let letters = Set(Glyphs.templates.keys)
        var misses: [String] = []
        for letter in letters.sorted() {
            for seed in [0.0, 1.0, 2.5] {
                let result = Glyphs.recognize(drawn(letter, seed: seed), among: letters, threshold: 0)
                if result?.0 != letter { misses.append("\(letter)→\(result?.0 ?? "-")") }
            }
        }
        #expect(misses.isEmpty, "\(misses)")
    }

    @Test("A narrower or wider letter still counts")
    func proportions() {
        for letter in ["M", "T", "S", "C", "L"] {
            for squash in [0.6, 1.4] {
                #expect(Glyphs.recognize(drawn(letter, squash: squash), among: ["M", "T", "S", "C", "L"])?.0 == letter,
                        "\(letter) at \(squash)")
            }
        }
    }

    /// An S as people draw it: narrower than tall, often slanted, the top bowl smaller, starting
    /// with a hook or ending short. The first S drawn by hand was missed (19 Dec 2026): narrow ones
    /// scored under the threshold while the matcher kept the template's square proportions.
    func s(top: Double = 0.25, bottom: Double = 0.25, slant: Double = 0, width: Double = 1,
           start: Double = 10, end: Double = -190, seed: Double = 1) -> [Point] {
        let mid = 1 - 2 * top
        let upper = Glyphs.arc(cx: 0.5, cy: mid + top, r: top, xScale: 0.5 / top, from: start, to: 270)
        let lower = Glyphs.arc(cx: 0.5, cy: mid - bottom, r: bottom, xScale: 0.5 / bottom, from: 90, to: end)
        return (upper + lower).enumerated().map { i, p in
            let n = Double(i)
            return Point(x: 40 + (p.x * width + slant * (p.y - 0.5)) * 25 + 0.6 * sin(n * 1.7 + seed),
                         y: 20 + p.y * 30 + 0.6 * cos(n * 2.3 + seed))
        }
    }

    @Test("A narrow, slanted or uneven S is an S", arguments: [
        (0.25, 0.25, 0.0, 0.6, 10.0, -190.0), (0.25, 0.25, 0.3, 0.6, 10, -190), (0.18, 0.3, 0, 0.6, 10, -190),
        (0.25, 0.25, 0, 0.45, 10, -190), (0.25, 0.25, 0, 0.6, 40, -150),
        (0.3, 0.2, 0, 1.4, 0, -190),
    ])
    func naturalS(top: Double, bottom: Double, slant: Double, width: Double, start: Double, end: Double) {
        let stroke = s(top: top, bottom: bottom, slant: slant, width: width, start: start, end: end)
        #expect(Glyphs.recognize(stroke, among: Set(Glyphs.templates.keys))?.0 == "S")
        #expect(Glyphs.recognize(stroke, among: ["S", "M", "T", "N"])?.0 == "S")
    }

    @Test("A scribble or a dot is no letter")
    func rejects() {
        let scribble = (0..<40).map { i in Point(x: Double(i % 7) * 3, y: Double((i * 5) % 11) * 2) }
        #expect(Glyphs.recognize(scribble, among: ["M", "T"]) == nil)
        #expect(Glyphs.recognize([Point(x: 1, y: 1), Point(x: 1, y: 1)], among: ["M"]) == nil)
    }
}

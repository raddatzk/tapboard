import AppKit
import SwiftUI

/// The app icon reduced to one colour for the menu bar: the trackpad with the slider on its right
/// edge and the tap in its top-left corner. The states follow docs/UX.md "Icon states".
///
/// Every state is a single filled path on an 18 pt canvas, the holes really cut out rather than
/// erased while drawing, so the same shape works as a template image and as a SwiftUI shape.
enum MenuBarIcon: CaseIterable {
    /// On: the pad filled, slider and tap cut out.
    case on
    /// Off or paused: the pad outlined.
    case off
    /// An excluded app is in front: outlined with a slash.
    case excluded

    static let size: CGFloat = 18

    /// The template image for the status item, with a dot while the permission is missing.
    func image(withDot dot: Bool = false) -> NSImage {
        let path = path(withDot: dot)
        let image = NSImage(size: NSSize(width: Self.size, height: Self.size), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(path)
            context.setFillColor(.black)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = dot ? String(localized: "tapboard needs a permission") : "tapboard"
        return image
    }

    /// The glyph from the top left, on a `size` × `size` canvas.
    func path(withDot dot: Bool = false) -> CGPath {
        let pad = CGPath(roundedRect: CGRect(x: 0.5, y: 2.5, width: 17, height: 13), cornerWidth: 3.2, cornerHeight: 3.2, transform: nil)
        // The track shows on both sides of the knob; any shorter above it and it reads as a spoon.
        let track = CGPath(roundedRect: CGRect(x: 12.4, y: 4.7, width: 1.2, height: 8.6), cornerWidth: 0.6, cornerHeight: 0.6, transform: nil)
        var marks = track.union(Self.circle(x: 13, y: 8.6, radius: 1.9))
        // The slash runs through the tap's corner, so that state goes without it.
        if self != .excluded { marks = marks.union(Self.circle(x: 4.9, y: 6.9, radius: 1.5)) }

        var glyph: CGPath
        switch self {
        case .on:
            glyph = pad.subtracting(marks)
        case .off, .excluded:
            let inner = CGPath(roundedRect: CGRect(x: 1.9, y: 3.9, width: 14.2, height: 10.2), cornerWidth: 1.8, cornerHeight: 1.8, transform: nil)
            glyph = pad.subtracting(inner).union(marks)
        }
        if self == .excluded {
            // Like the slashed SF Symbols: a gap on both sides keeps the line apart from the glyph.
            let line = CGMutablePath()
            line.move(to: CGPoint(x: 2.6, y: 1.5))
            line.addLine(to: CGPoint(x: 15.4, y: 16.5))
            glyph = glyph.subtracting(line.copy(strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 10))
                .union(line.copy(strokingWithWidth: 1.5, lineCap: .round, lineJoin: .round, miterLimit: 10))
        }
        if dot {
            glyph = glyph.subtracting(Self.circle(x: 15, y: 3.2, radius: 3.9)).union(Self.circle(x: 15, y: 3.2, radius: 2.6))
        }
        return glyph
    }

    private static func circle(x: CGFloat, y: CGFloat, radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2), transform: nil)
    }
}

/// The glyph as a SwiftUI shape, scaled to fit (the popover's header).
struct MenuBarIconShape: Shape {
    var icon: MenuBarIcon

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / MenuBarIcon.size
        let offset = CGSize(width: (rect.width - MenuBarIcon.size * scale) / 2, height: (rect.height - MenuBarIcon.size * scale) / 2)
        return Path(icon.path()).applying(CGAffineTransform(translationX: rect.minX + offset.width, y: rect.minY + offset.height).scaledBy(x: scale, y: scale))
    }
}

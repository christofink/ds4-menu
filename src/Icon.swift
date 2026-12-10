import AppKit

struct StatusIcon {
    /// Template image of the chip frame and pins.
    let chip: NSImage
    /// Template image of the DwarfStar emblem, tinted to show service status.
    let emblem: NSImage
    /// Position of the emblem within the chip, measured from the bottom-left corner.
    let emblemRect: NSRect
}

/// Draw the menu bar chip and its independently tinted DwarfStar emblem.
func makeDwarfStarChipStatusIcon() -> StatusIcon {
    let size = NSSize(width: 28, height: 20)
    let emblemRect = NSRect(x: 7, y: 5, width: 14, height: 10)

    let chip = NSImage(size: size, flipped: false) { _ in
        let outline = NSBezierPath(roundedRect: NSRect(x: 4.5, y: 3.6, width: 19, height: 12.8),
                                   xRadius: 2, yRadius: 2)
        let pins = NSBezierPath()
        for x: CGFloat in [9, 14, 19] {
            pins.move(to: NSPoint(x: x, y: 1.5))
            pins.line(to: NSPoint(x: x, y: 3.6))
            pins.move(to: NSPoint(x: x, y: 16.4))
            pins.line(to: NSPoint(x: x, y: 18.5))
        }
        for y: CGFloat in [7.5, 12.5] {
            pins.move(to: NSPoint(x: 2, y: y))
            pins.line(to: NSPoint(x: 4.5, y: y))
            pins.move(to: NSPoint(x: 23.5, y: y))
            pins.line(to: NSPoint(x: 26, y: y))
        }
        NSColor.black.setStroke()
        outline.lineWidth = 1.8
        pins.lineWidth = 1.8
        pins.lineCapStyle = .round
        outline.stroke()
        pins.stroke()
        return true
    }
    chip.isTemplate = true

    let emblem = NSImage(size: emblemRect.size, flipped: true) { _ in
        // Coordinates match the approved emblem in the 28 × 20 icon preview.
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: x - 7, y: y - 5)
        }
        let path = NSBezierPath()
        path.move(to: point(7.5, 13.4))
        path.line(to: point(8.6, 13.4))
        path.curve(to: point(9.5, 9.6), controlPoint1: point(7.6, 12.2), controlPoint2: point(8.2, 10.7))
        path.curve(to: point(10.3, 11.3), controlPoint1: point(9.4, 10.7), controlPoint2: point(9.9, 11.2))
        path.curve(to: point(11.4, 8.4), controlPoint1: point(10.1, 10.2), controlPoint2: point(10.5, 9.2))
        path.line(to: point(11.6, 7))
        path.line(to: point(13.8, 5.5))
        path.line(to: point(16.8, 6.4))
        path.line(to: point(17.2, 11.2))
        path.curve(to: point(17.8, 9.5), controlPoint1: point(17.7, 10.9), controlPoint2: point(18, 10.3))
        path.curve(to: point(18.9, 13.4), controlPoint1: point(19.3, 10.6), controlPoint2: point(19.9, 12.4))
        path.line(to: point(20.5, 13.4))
        path.line(to: point(20.5, 14.5))
        path.line(to: point(7.5, 14.5))
        path.close()

        path.move(to: point(12.3, 7.6))
        path.line(to: point(12.2, 12.3))
        path.line(to: point(13.4, 11.5))
        path.line(to: point(13.5, 6.7))
        path.close()
        path.windingRule = .evenOdd
        NSColor.black.setFill()
        path.fill()
        return true
    }
    emblem.isTemplate = true
    return StatusIcon(chip: chip, emblem: emblem, emblemRect: emblemRect)
}

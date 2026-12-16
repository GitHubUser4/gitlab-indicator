import AppKit

// Finder window-button style state circles (iteration 3): vertical
// gradient (lighter at the top, saturated at the bottom), a darker
// border ring and a soft highlight near the top. One drawing routine
// serves the menu-bar image, the panel circles and the design preview
// render, so the look is identical everywhere.
//
// Coordinates: the drawing expects the current graphics context with
// the origin at the bottom-left (y grows up), which is what
// NSImage(size:flipped:false) and NSBitmapImageRep contexts provide.

public enum StateCircleDrawing {

    /// Palette for one circle: gradient stops and border.
    struct Palette {
        var top: NSColor
        var middle: NSColor
        var bottom: NSColor
        var border: NSColor
    }

    private static func srgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    private static func lightened(_ color: NSColor, by fraction: CGFloat) -> NSColor {
        color.blended(withFraction: fraction, of: .white) ?? color
    }

    private static func darkened(_ color: NSColor, by fraction: CGFloat) -> NSColor {
        color.blended(withFraction: fraction, of: .black) ?? color
    }

    static func palette(for state: RepoState?) -> Palette {
        // GitLab status colors (0.4.0, variant A) with the
        // window-button gradient recipe: success green #1AAA55,
        // running blue #1F75CB, warning orange #FCA326,
        // unavailable gray #737278. Failed is burnt orange #E8590C
        // since 0.5.0, not GitLab red: the pipeline installs the
        // last working build on failure, so the stand is alive and
        // red overstates the alarm (decision 16.12.2026). The nil
        // palette is the neutral empty-configuration circle.
        let base: NSColor
        let border: NSColor
        switch state {
        case .failed:
            base = srgb(0xE8590C)
            border = srgb(0xC24A08)
        case .building:
            base = srgb(0x1F75CB)
            border = srgb(0x145A9E)
        case .unavailable:
            base = srgb(0x737278)
            border = srgb(0x55565C)
        case .attention:
            base = srgb(0xFCA326)
            border = srgb(0xC77F0A)
        case .success:
            base = srgb(0x1AAA55)
            border = srgb(0x128544)
        case nil:
            base = srgb(0xC7C7CC)
            border = srgb(0x8E8E93)
        }
        return Palette(
            top: lightened(base, by: 0.38),
            middle: base,
            bottom: darkened(base, by: 0.10),
            border: border
        )
    }

    /// Draw one state circle filling `rect`.
    ///
    /// - Parameters:
    ///   - state: repository state, or nil for the gray
    ///     empty-configuration circle (never carries a symbol).
    ///   - showSymbol: draw the GitLab state symbol (✓, ↻, ×, !, ⊘)
    ///     inside. The attention state becomes a warning triangle.
    ///   - alpha: overall opacity. The building blink off-phase
    ///     passes 0.25, fading gradient, border and symbol together.
    ///   - rotation: degrees for the building arc, advanced by the
    ///     app's animation tick so the arc spins like GitLab's.
    public static func draw(in rect: NSRect, state: RepoState?, showSymbol: Bool, alpha: CGFloat = 1, rotation: CGFloat = 0) {
        let diameter = min(rect.width, rect.height)
        guard diameter > 0 else { return }
        let circleRect = NSRect(
            x: rect.midX - diameter / 2,
            y: rect.midY - diameter / 2,
            width: diameter,
            height: diameter
        )
        let palette = palette(for: state)
        let faded = { (color: NSColor) in color.withAlphaComponent(alpha) }

        // GitLab warning is a triangle, not a circle.
        if showSymbol, state == .attention {
            drawWarningTriangle(in: circleRect, palette: palette, alpha: alpha)
            return
        }

        // Gradient fill, clipped to the circle.
        let path = NSBezierPath(ovalIn: circleRect)
        NSGraphicsContext.saveGraphicsState()
        path.setClip()
        let gradient = NSGradient(
            colors: [faded(palette.top), faded(palette.middle), faded(palette.bottom)],
            atLocations: [0, 0.55, 1],
            colorSpace: .sRGB
        )
        gradient?.draw(
            from: NSPoint(x: circleRect.midX, y: circleRect.maxY),
            to: NSPoint(x: circleRect.midX, y: circleRect.minY),
            options: []
        )
        drawHighlight(in: circleRect, alpha: alpha)
        NSGraphicsContext.restoreGraphicsState()

        // Border ring, drawn inside the circle edge.
        let lineWidth = min(1.25, max(0.6, diameter * 0.07))
        let borderPath = NSBezierPath(ovalIn: circleRect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
        borderPath.lineWidth = lineWidth
        faded(palette.border).setStroke()
        borderPath.stroke()

        if showSymbol, let state {
            drawSymbol(state.symbolKind, in: circleRect, darkForeground: state.symbolUsesDarkForeground, alpha: alpha, rotation: rotation)
        }
    }

    /// GitLab warning triangle: orange gradient fill, darker border,
    /// dark exclamation mark.
    private static func drawWarningTriangle(in rect: NSRect, palette: Palette, alpha: CGFloat) {
        let faded = { (color: NSColor) in color.withAlphaComponent(alpha) }
        let d = rect.width
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.midX, y: rect.maxY - d * 0.04))
        path.line(to: NSPoint(x: rect.maxX - d * 0.05, y: rect.minY + d * 0.10))
        path.line(to: NSPoint(x: rect.minX + d * 0.05, y: rect.minY + d * 0.10))
        path.close()

        NSGraphicsContext.saveGraphicsState()
        path.setClip()
        let gradient = NSGradient(
            colors: [faded(palette.top), faded(palette.middle), faded(palette.bottom)],
            atLocations: [0, 0.55, 1],
            colorSpace: .sRGB
        )
        gradient?.draw(
            from: NSPoint(x: rect.midX, y: rect.maxY),
            to: NSPoint(x: rect.midX, y: rect.minY),
            options: []
        )
        NSGraphicsContext.restoreGraphicsState()

        let lineWidth = min(1.25, max(0.6, d * 0.07))
        path.lineWidth = lineWidth
        path.lineJoinStyle = .round
        faded(palette.border).setStroke()
        path.stroke()

        drawSymbol(.warning, in: rect, darkForeground: true, alpha: alpha, rotation: 0)
    }

    /// Soft glossy ellipse in the upper part of the circle, fading to
    /// transparent so it reads as a sheen rather than a hard spot.
    private static func drawHighlight(in circleRect: NSRect, alpha: CGFloat) {
        let d = circleRect.width
        let ellipseRect = NSRect(
            x: circleRect.midX - d * 0.31,
            y: circleRect.midY + d * 0.08,
            width: d * 0.62,
            height: d * 0.34
        )
        let ellipse = NSBezierPath(ovalIn: ellipseRect)
        NSGraphicsContext.saveGraphicsState()
        ellipse.setClip()
        let sheen = NSGradient(
            colors: [
                NSColor.white.withAlphaComponent(0.50 * alpha),
                NSColor.white.withAlphaComponent(0)
            ],
            atLocations: [0, 1],
            colorSpace: .sRGB
        )
        let center = NSPoint(x: ellipseRect.midX, y: ellipseRect.midY)
        sheen?.draw(fromCenter: center, radius: 0, toCenter: center, radius: ellipseRect.width / 2, options: [])
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Vector symbols, sized from the diameter so they stay legible at
    /// 12 pt and in the small panel circles. Shapes follow GitLab's
    /// status icons: check, spinning arc, cross, exclamation, slash.
    private static func drawSymbol(_ kind: StateSymbolKind, in circleRect: NSRect, darkForeground: Bool, alpha: CGFloat, rotation: CGFloat) {
        let d = circleRect.width
        let color = darkForeground
            ? srgb(0x3D2A00).withAlphaComponent(alpha)
            : NSColor.white.withAlphaComponent(alpha)
        color.setStroke()
        color.setFill()

        // Unit-space helper: x right, y up, origin at circle bottom-left.
        func point(_ ux: CGFloat, _ uy: CGFloat) -> NSPoint {
            NSPoint(x: circleRect.minX + ux * d, y: circleRect.minY + uy * d)
        }

        let strokeWidth = max(0.9, d * 0.13)

        switch kind {
        case .checkmark:
            let path = NSBezierPath()
            path.lineWidth = strokeWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: point(0.26, 0.50))
            path.line(to: point(0.43, 0.30))
            path.line(to: point(0.75, 0.72))
            path.stroke()
        case .arc:
            // 300-degree arc with an arrowhead, rotated by the app's
            // animation tick so it spins like GitLab's running icon.
            let center = NSPoint(x: circleRect.midX, y: circleRect.midY)
            let radius = d * 0.24
            let start = rotation + 90
            let path = NSBezierPath()
            path.lineWidth = strokeWidth
            path.lineCapStyle = .round
            path.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: start + 300)
            path.stroke()
            let headAngle = (start + 300) * .pi / 180
            let tip = NSPoint(x: center.x + radius * cos(headAngle), y: center.y + radius * sin(headAngle))
            let tangent = headAngle + .pi / 2
            let back = strokeWidth * 1.5
            let left = NSPoint(x: tip.x + back * cos(tangent + 2.6), y: tip.y + back * sin(tangent + 2.6))
            let right = NSPoint(x: tip.x + back * cos(tangent - 2.6), y: tip.y + back * sin(tangent - 2.6))
            let head = NSBezierPath()
            head.move(to: tip)
            head.line(to: left)
            head.line(to: right)
            head.close()
            head.fill()
        case .cross:
            let path = NSBezierPath()
            path.lineWidth = strokeWidth
            path.lineCapStyle = .round
            path.move(to: point(0.31, 0.69))
            path.line(to: point(0.69, 0.31))
            path.move(to: point(0.31, 0.31))
            path.line(to: point(0.69, 0.69))
            path.stroke()
        case .warning:
            // Exclamation, seated low so it fits the warning triangle.
            let barWidth = max(1.0, d * 0.14)
            let barRect = NSRect(
                x: circleRect.midX - barWidth / 2,
                y: point(0, 0.36).y,
                width: barWidth,
                height: d * 0.28
            )
            NSBezierPath(roundedRect: barRect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
            let dotRadius = max(0.75, d * 0.08)
            let dotCenter = point(0.5, 0.22)
            NSBezierPath(ovalIn: NSRect(
                x: dotCenter.x - dotRadius,
                y: dotCenter.y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            )).fill()
        case .slash:
            let path = NSBezierPath()
            path.lineWidth = strokeWidth
            path.lineCapStyle = .round
            path.move(to: point(0.30, 0.30))
            path.line(to: point(0.70, 0.70))
            path.stroke()
        }
    }

    /// Convenience: a standalone NSImage of one circle, used by the
    /// SwiftUI panel so panel and tray share the exact same rendering.
    public static func image(diameter: CGFloat, state: RepoState?, showSymbol: Bool, alpha: CGFloat = 1, rotation: CGFloat = 0) -> NSImage {
        let size = NSSize(width: diameter, height: diameter)
        let image = NSImage(size: size, flipped: false) { rect in
            draw(in: rect, state: state, showSymbol: showSymbol, alpha: alpha, rotation: rotation)
            return true
        }
        image.isTemplate = false
        return image
    }
}

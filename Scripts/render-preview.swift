import AppKit
import Foundation

// Renders icon-design-0.4.0-preview.png with the app's own drawing
// code (StateCircleDrawing from GitLabIndicatorCore), so the preview
// shows the real rendering, not a mockup.
//
// Build and run on the Mac, from the app folder:
//   swiftc Sources/GitLabIndicatorCore/*.swift Scripts/render-preview.swift -o /tmp/render-preview
//   /tmp/render-preview icon-design-0.4.0-preview.png

@main
struct RenderPreview {
    static let states: [RepoState?] = [.failed, .building, .attention, .success, .unavailable, nil]
    static let captions = ["упал", "идёт сборка", "внимание", "успех", "нет связи", "не настроено"]

    static let width: CGFloat = 1024
    static let height: CGFloat = 676
    static let scale: CGFloat = 3
    static let margin: CGFloat = 28

    static func srgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    /// Rect given in top-down layout coordinates (y measured from the
    /// top edge), converted to the context's bottom-up space.
    static func rect(x: CGFloat, top: CGFloat, width w: CGFloat, height h: CGFloat) -> NSRect {
        NSRect(x: x, y: height - top - h, width: w, height: h)
    }

    static func drawText(_ text: String, x: CGFloat, top: CGFloat, font: NSFont, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        (text as NSString).draw(in: rect(x: x, top: top, width: width - x - margin, height: font.pointSize * 1.5), withAttributes: attrs)
    }

    static func drawCenteredText(_ text: String, centerX: CGFloat, top: CGFloat, font: NSFont, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(in: rect(x: centerX - size.width / 2, top: top, width: size.width + 2, height: font.pointSize * 1.5), withAttributes: attrs)
    }

    static func drawCircle(centerX: CGFloat, top: CGFloat, diameter: CGFloat, state: RepoState?, showSymbol: Bool, alpha: CGFloat = 1) {
        StateCircleDrawing.draw(
            in: rect(x: centerX - diameter / 2, top: top, width: diameter, height: diameter),
            state: state,
            showSymbol: showSymbol,
            alpha: alpha
        )
    }

    /// Enlarged row of all five states with captions.
    static func enlargedRow(top: CGFloat, showSymbol: Bool) {
        let d: CGFloat = 88
        let spacing: CGFloat = 30
        let total = CGFloat(states.count) * d + CGFloat(states.count - 1) * spacing
        var cx = (width - total) / 2 + d / 2
        for (index, state) in states.enumerated() {
            drawCircle(centerX: cx, top: top, diameter: d, state: state, showSymbol: showSymbol)
            drawCenteredText(captions[index], centerX: cx, top: top + d + 4, font: .systemFont(ofSize: 12), color: srgb(0xAEAEB2))
            cx += d + spacing
        }
    }

    /// Menu-bar strip at the real tray size (18 pt since 0.4.0).
    static func strip(top: CGFloat, dark: Bool, showSymbol: Bool) {
        let stripHeight: CGFloat = 46
        let stripRect = rect(x: margin, top: top, width: width - 2 * margin, height: stripHeight)
        (dark ? srgb(0x111113) : srgb(0xF5F5F7)).setFill()
        NSBezierPath(rect: stripRect).fill()
        let labelColor = dark ? srgb(0xAEAEB2) : srgb(0x6E6E73)
        drawText(dark ? "тёмный" : "светлый", x: width - margin - 70, top: top + 14, font: .systemFont(ofSize: 12), color: labelColor)

        var x = margin + 18
        for diameter in [18] as [CGFloat] {
            let groupWidth = CGFloat(states.count) * diameter + CGFloat(states.count - 1) * 6
            var cx = x + diameter / 2
            for state in states {
                drawCircle(centerX: cx, top: top + (30 - diameter) / 2 + 2, diameter: diameter, state: state, showSymbol: showSymbol)
                cx += diameter + 6
            }
            drawCenteredText("\(Int(diameter)) pt", centerX: x + groupWidth / 2, top: top + 32, font: .systemFont(ofSize: 10), color: labelColor)
            x += groupWidth + 40
        }
    }

    static func main() {
        let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-design-0.4.0-preview.png"

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(width * scale),
            pixelsHigh: Int(height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            FileHandle.standardError.write(Data("cannot create bitmap\n".utf8))
            exit(1)
        }
        rep.size = NSSize(width: width, height: height)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            FileHandle.standardError.write(Data("cannot create context\n".utf8))
            exit(1)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context

        srgb(0x26262A).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()

        let titleFont = NSFont.systemFont(ofSize: 20, weight: .bold)
        let sectionFont = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let white = NSColor.white

        drawText("GitLabIndicator 0.4.0 — значки как в GitLab, с градиентом", x: margin, top: 24, font: titleFont, color: white)

        drawText("Знаки выключены: кружки-бусины с градиентом (увеличено)", x: margin, top: 62, font: sectionFont, color: white)
        enlargedRow(top: 88, showSymbol: false)

        drawText("Знаки включены — по умолчанию с 0.4.0", x: margin, top: 208, font: sectionFont, color: white)
        enlargedRow(top: 234, showSymbol: true)

        drawText("Реальный размер в меню-баре", x: margin, top: 354, font: sectionFont, color: white)
        drawText("Знаки выключены", x: margin, top: 380, font: .systemFont(ofSize: 13), color: srgb(0xD1D1D6))
        strip(top: 400, dark: true, showSymbol: false)
        strip(top: 450, dark: false, showSymbol: false)
        drawText("Знаки включены", x: margin, top: 504, font: .systemFont(ofSize: 13), color: srgb(0xD1D1D6))
        strip(top: 524, dark: true, showSymbol: true)
        strip(top: 574, dark: false, showSymbol: true)

        // Blink off-phase and panel sizes on one dark strip.
        let blinkTop: CGFloat = 628
        let stripRect = rect(x: margin, top: blinkTop, width: width - 2 * margin, height: 34)
        srgb(0x111113).setFill()
        NSBezierPath(rect: stripRect).fill()
        drawCircle(centerX: margin + 28, top: blinkTop + 8, diameter: 18, state: .building, showSymbol: true)
        drawCircle(centerX: margin + 56, top: blinkTop + 8, diameter: 18, state: .building, showSymbol: true, alpha: 0.25)
        drawText("мигание: фаза off — альфа 0.25", x: margin + 76, top: blinkTop + 9, font: .systemFont(ofSize: 12), color: srgb(0xAEAEB2))
        var cx = margin + 340
        for state in states {
            drawCircle(centerX: cx, top: blinkTop + 12, diameter: 9, state: state, showSymbol: true)
            cx += 16
        }
        cx += 10
        for state in states {
            drawCircle(centerX: cx, top: blinkTop + 13, diameter: 8, state: state, showSymbol: true)
            cx += 15
        }
        drawText("панель: 9 и 8 pt", x: cx + 4, top: blinkTop + 9, font: .systemFont(ofSize: 12), color: srgb(0xAEAEB2))

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        guard let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("cannot encode png\n".utf8))
            exit(1)
        }
        do {
            try png.write(to: URL(fileURLWithPath: outputPath))
            print("wrote \(outputPath)")
        } catch {
            FileHandle.standardError.write(Data("write failed: \(error)\n".utf8))
            exit(1)
        }
    }
}

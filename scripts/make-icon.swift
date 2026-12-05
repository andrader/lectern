// Draws the Lectern app icon into an .iconset directory (CoreGraphics via AppKit, macOS tools only).
// Usage: swift scripts/make-icon.swift <output.iconset>
// Called by scripts/make-icon.sh, which turns the iconset into Resources/AppIcon.icns with iconutil.
import AppKit

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

/// Draws the icon on a 1024x1024 design grid into the current graphics context.
func drawIcon() {
    // Plate: standard macOS icon grid (824 pt square inside 1024 pt, corner radius ~185 pt).
    let plate = NSRect(x: 100, y: 100, width: 824, height: 824)
    let platePath = NSBezierPath(roundedRect: plate, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x000000, alpha: 0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -14)
    shadow.shadowBlurRadius = 24
    shadow.set()
    color(0x151828).setFill()
    platePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    platePath.addClip()
    NSGradient(colors: [color(0x353D63), color(0x12141F)])!.draw(in: plate, angle: -90)
    // Soft highlight near the top edge.
    NSGradient(colors: [color(0xFFFFFF, alpha: 0.10), color(0xFFFFFF, alpha: 0)])!
        .draw(in: NSRect(x: 100, y: 600, width: 824, height: 324), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Lectern body (tapered) and slanted reading desk.
    let body = NSBezierPath()
    body.move(to: NSPoint(x: 352, y: 160))
    body.line(to: NSPoint(x: 672, y: 160))
    body.line(to: NSPoint(x: 690, y: 345))
    body.line(to: NSPoint(x: 334, y: 345))
    body.close()
    NSGradient(colors: [color(0x7F89AE), color(0xA4ADCB)])!.draw(in: body, angle: 90)

    let desk = NSBezierPath()
    desk.move(to: NSPoint(x: 262, y: 410))
    desk.line(to: NSPoint(x: 762, y: 410))
    desk.line(to: NSPoint(x: 716, y: 345))
    desk.line(to: NSPoint(x: 308, y: 345))
    desk.close()
    color(0xD7DCEB).setFill()
    desk.fill()

    // Post holding the slide.
    color(0x8E97B5).setFill()
    NSBezierPath(rect: NSRect(x: 492, y: 410, width: 40, height: 70)).fill()

    // Slide (16:10) with a play mark.
    let slide = NSRect(x: 232, y: 470, width: 560, height: 350)
    let slidePath = NSBezierPath(roundedRect: slide, xRadius: 30, yRadius: 30)
    NSGraphicsContext.saveGraphicsState()
    let slideShadow = NSShadow()
    slideShadow.shadowColor = color(0x000000, alpha: 0.35)
    slideShadow.shadowOffset = NSSize(width: 0, height: -8)
    slideShadow.shadowBlurRadius = 16
    slideShadow.set()
    color(0xF5F7FC).setFill()
    slidePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Title bars hint at slide content.
    color(0xC9CFE0).setFill()
    NSBezierPath(roundedRect: NSRect(x: 272, y: 770, width: 200, height: 18), xRadius: 9, yRadius: 9).fill()
    NSBezierPath(roundedRect: NSRect(x: 272, y: 738, width: 130, height: 14), xRadius: 7, yRadius: 7).fill()

    let play = NSBezierPath()
    let cx: CGFloat = 512, cy: CGFloat = 610, r: CGFloat = 80
    play.move(to: NSPoint(x: cx - r * 0.6, y: cy + r))
    play.line(to: NSPoint(x: cx - r * 0.6, y: cy - r))
    play.line(to: NSPoint(x: cx + r * 1.0, y: cy))
    play.close()
    play.lineJoinStyle = .round
    play.lineWidth = 18
    color(0xFF6B4A).setFill()
    color(0xFF6B4A).setStroke()
    play.fill()
    play.stroke()
}

func writePNG(pixels: Int, to url: URL) {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("cannot create bitmap for \(pixels)px")
    }
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    context.imageInterpolation = .high
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("cannot encode \(url.lastPathComponent)")
    }
    do { try data.write(to: url) } catch { fatalError("cannot write \(url.path): \(error)") }
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.iconset>\n".utf8))
    exit(2)
}
let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let entries: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for entry in entries {
    writePNG(pixels: entry.pixels, to: outDir.appendingPathComponent("\(entry.name).png"))
}
print("wrote \(entries.count) PNGs to \(outDir.path)")

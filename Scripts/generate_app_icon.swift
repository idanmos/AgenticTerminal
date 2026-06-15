import AppKit
import Foundation

struct IconSize {
    let points: Int
    let scale: Int

    var pixels: Int { points * scale }
    var filename: String { "AppIcon-\(points)x\(points)@\(scale)x.png" }
}

let iconSizes = [
    IconSize(points: 16, scale: 1),
    IconSize(points: 16, scale: 2),
    IconSize(points: 32, scale: 1),
    IconSize(points: 32, scale: 2),
    IconSize(points: 128, scale: 1),
    IconSize(points: 128, scale: 2),
    IconSize(points: 256, scale: 1),
    IconSize(points: 256, scale: 2),
    IconSize(points: 512, scale: 1),
    IconSize(points: 512, scale: 2)
]

let projectRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let outputDirectory = projectRoot
    .appendingPathComponent("AgenticTerminal")
    .appendingPathComponent("Assets.xcassets")
    .appendingPathComponent("AppIcon.appiconset")

try FileManager.default.createDirectory(
    at: outputDirectory,
    withIntermediateDirectories: true
)

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        calibratedRed: red / 255,
        green: green / 255,
        blue: blue / 255,
        alpha: alpha
    )
}

func drawRoundedRect(_ rect: NSRect, radius: CGFloat, fill: NSColor) {
    fill.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}

func drawRoundedRectStroke(_ rect: NSRect, radius: CGFloat, color: NSColor, width: CGFloat) {
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    path.lineWidth = width
    color.setStroke()
    path.stroke()
}

func drawLine(from start: CGPoint, to end: CGPoint, width: CGFloat, color: NSColor) {
    let path = NSBezierPath()
    path.move(to: start)
    path.line(to: end)
    path.lineWidth = width
    path.lineCapStyle = .round
    color.setStroke()
    path.stroke()
}

func drawTerminalGlyph(_ text: String, at point: CGPoint, size: CGFloat, color: NSColor) {
    let font = NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.alignment = .left

    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: paragraphStyle,
        .kern: -1 * (size / 84)
    ]

    NSAttributedString(string: text, attributes: attributes).draw(at: point)
}

func drawCircle(center: CGPoint, radius: CGFloat, fill: NSColor, stroke: NSColor? = nil, strokeWidth: CGFloat = 0) {
    let rect = NSRect(
        x: center.x - radius,
        y: center.y - radius,
        width: radius * 2,
        height: radius * 2
    )
    let path = NSBezierPath(ovalIn: rect)
    fill.setFill()
    path.fill()

    if let stroke {
        path.lineWidth = strokeWidth
        stroke.setStroke()
        path.stroke()
    }
}

func drawIconCanvas(size: CGFloat) {
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: size, height: size).fill()

    let scale = size / 1024
    let canvas = NSRect(x: 0, y: 0, width: size, height: size)
    let iconRect = canvas.insetBy(dx: 88 * scale, dy: 88 * scale)
    let cornerRadius = 190 * scale

    let context = NSGraphicsContext.current?.cgContext
    context?.saveGState()
    context?.setShadow(
        offset: CGSize(width: 0, height: -24 * scale),
        blur: 48 * scale,
        color: color(0, 0, 0, 0.30).cgColor
    )

    let backgroundPath = NSBezierPath(
        roundedRect: iconRect,
        xRadius: cornerRadius,
        yRadius: cornerRadius
    )
    backgroundPath.addClip()

    NSGradient(
        colors: [
            color(31, 126, 240),
            color(18, 102, 222)
        ]
    )?.draw(in: iconRect, angle: 90)

    context?.restoreGState()

    context?.saveGState()
    NSBezierPath(
        roundedRect: iconRect,
        xRadius: cornerRadius,
        yRadius: cornerRadius
    ).addClip()
    NSGradient(
        colors: [
            color(255, 255, 255, 0.16),
            color(255, 255, 255, 0.02)
        ]
    )?.draw(
        in: NSRect(
            x: iconRect.minX,
            y: iconRect.midY,
            width: iconRect.width,
            height: iconRect.height / 2
        ),
        angle: 90
    )
    context?.restoreGState()

    context?.saveGState()
    context?.setShadow(
        offset: CGSize(width: 0, height: 0),
        blur: 10 * scale,
        color: color(0, 48, 120, 0.20).cgColor
    )

    let terminalRect = NSRect(
        x: 244 * scale,
        y: 314 * scale,
        width: 536 * scale,
        height: 396 * scale
    )
    drawRoundedRect(
        terminalRect,
        radius: 54 * scale,
        fill: color(255, 255, 255)
    )

    drawRoundedRect(
        terminalRect.insetBy(dx: 26 * scale, dy: 26 * scale),
        radius: 36 * scale,
        fill: color(18, 102, 222)
    )

    drawLine(
        from: CGPoint(x: terminalRect.minX + 58 * scale, y: terminalRect.maxY - 92 * scale),
        to: CGPoint(x: terminalRect.maxX - 58 * scale, y: terminalRect.maxY - 92 * scale),
        width: 10 * scale,
        color: color(255, 255, 255, 0.28)
    )

    let chevron = NSBezierPath()
    chevron.move(to: CGPoint(x: 382 * scale, y: 556 * scale))
    chevron.line(to: CGPoint(x: 486 * scale, y: 482 * scale))
    chevron.line(to: CGPoint(x: 382 * scale, y: 408 * scale))
    chevron.lineWidth = 46 * scale
    chevron.lineCapStyle = .round
    chevron.lineJoinStyle = .round
    color(255, 255, 255).setStroke()
    chevron.stroke()

    context?.restoreGState()

    let highlight = NSBezierPath(
        roundedRect: iconRect.insetBy(dx: 10 * scale, dy: 10 * scale),
        xRadius: cornerRadius - 10 * scale,
        yRadius: cornerRadius - 10 * scale
    )
    highlight.lineWidth = 4 * scale
    color(255, 255, 255, 0.16).setStroke()
    highlight.stroke()
}

func renderIconPNG(size: Int) -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Could not create \(size)x\(size) bitmap")
    }

    bitmap.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    drawIconCanvas(size: CGFloat(size))
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode \(size)x\(size) PNG")
    }

    return pngData
}

for iconSize in iconSizes {
    let pngData = renderIconPNG(size: iconSize.pixels)
    try pngData.write(to: outputDirectory.appendingPathComponent(iconSize.filename))
}

let contents: [String: Any] = [
    "images": iconSizes.map { iconSize in
        [
            "filename": iconSize.filename,
            "idiom": "mac",
            "scale": "\(iconSize.scale)x",
            "size": "\(iconSize.points)x\(iconSize.points)"
        ]
    },
    "info": [
        "author": "xcode",
        "version": 1
    ]
]

let contentsData = try JSONSerialization.data(
    withJSONObject: contents,
    options: [.prettyPrinted, .sortedKeys]
)
try contentsData.write(to: outputDirectory.appendingPathComponent("Contents.json"))

print("Generated \(iconSizes.count) app icon files in \(outputDirectory.path)")

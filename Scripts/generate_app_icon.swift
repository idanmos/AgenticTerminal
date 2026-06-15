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
    let iconRect = canvas.insetBy(dx: 86 * scale, dy: 86 * scale)
    let cornerRadius = 172 * scale

    let context = NSGraphicsContext.current?.cgContext
    context?.saveGState()
    context?.setShadow(
        offset: CGSize(width: 0, height: -28 * scale),
        blur: 54 * scale,
        color: color(0, 0, 0, 0.46).cgColor
    )

    let backgroundPath = NSBezierPath(
        roundedRect: iconRect,
        xRadius: cornerRadius,
        yRadius: cornerRadius
    )
    backgroundPath.addClip()

    NSGradient(
        colors: [
            color(56, 58, 59),
            color(24, 25, 27),
            color(9, 10, 12)
        ]
    )?.draw(in: iconRect, angle: 90)

    NSGradient(
        colors: [
            color(255, 255, 255, 0.18),
            color(255, 255, 255, 0.04),
            color(255, 255, 255, 0)
        ]
    )?.draw(
        in: NSRect(
            x: iconRect.minX + 30 * scale,
            y: iconRect.midY + 54 * scale,
            width: iconRect.width - 60 * scale,
            height: iconRect.height * 0.42
        ),
        angle: 90
    )

    context?.restoreGState()

    context?.saveGState()
    let aiGlowRect = NSRect(
        x: iconRect.midX - 34 * scale,
        y: iconRect.minY + 84 * scale,
        width: iconRect.width * 0.70,
        height: iconRect.height * 0.70
    )
    NSBezierPath(
        roundedRect: iconRect,
        xRadius: cornerRadius,
        yRadius: cornerRadius
    ).addClip()
    NSBezierPath(ovalIn: aiGlowRect).addClip()
    NSGradient(
        colors: [
            color(38, 151, 255, 0.34),
            color(111, 228, 255, 0.08),
            color(0, 0, 0, 0)
        ]
    )?.draw(in: aiGlowRect, angle: 34)
    context?.restoreGState()

    let topInset = iconRect.insetBy(dx: 44 * scale, dy: 46 * scale)
    drawRoundedRect(
        NSRect(
            x: topInset.minX,
            y: topInset.maxY - 92 * scale,
            width: topInset.width,
            height: 78 * scale
        ),
        radius: 34 * scale,
        fill: color(255, 255, 255, 0.055)
    )

    drawTerminalGlyph(
        ">_",
        at: CGPoint(x: 240 * scale, y: 340 * scale),
        size: 194 * scale,
        color: color(238, 242, 244, 0.96)
    )

    context?.saveGState()
    context?.setShadow(
        offset: CGSize(width: 0, height: 0),
        blur: 24 * scale,
        color: color(91, 196, 255, 0.75).cgColor
    )

    let nodes = [
        CGPoint(x: 628 * scale, y: 650 * scale),
        CGPoint(x: 736 * scale, y: 700 * scale),
        CGPoint(x: 804 * scale, y: 608 * scale),
        CGPoint(x: 718 * scale, y: 542 * scale),
        CGPoint(x: 618 * scale, y: 524 * scale)
    ]

    let links = [
        (0, 1),
        (1, 2),
        (2, 3),
        (3, 4),
        (4, 0),
        (0, 3),
        (1, 3)
    ]

    for link in links {
        drawLine(
            from: nodes[link.0],
            to: nodes[link.1],
            width: 11 * scale,
            color: color(75, 177, 255, 0.48)
        )
    }

    for (index, node) in nodes.enumerated() {
        let radius = (index == 2 ? 22 : 18) * scale
        drawCircle(
            center: node,
            radius: radius,
            fill: color(118, 220, 255, index == 2 ? 1 : 0.94),
            stroke: color(255, 255, 255, 0.62),
            strokeWidth: 3 * scale
        )
    }
    context?.restoreGState()

    context?.saveGState()
    context?.setShadow(
        offset: CGSize(width: 0, height: 0),
        blur: 18 * scale,
        color: color(76, 168, 255, 0.55).cgColor
    )
    drawLine(
        from: CGPoint(x: 352 * scale, y: 296 * scale),
        to: CGPoint(x: 548 * scale, y: 296 * scale),
        width: 18 * scale,
        color: color(96, 201, 255, 0.94)
    )
    context?.restoreGState()

    let highlight = NSBezierPath(
        roundedRect: iconRect.insetBy(dx: 11 * scale, dy: 11 * scale),
        xRadius: cornerRadius - 11 * scale,
        yRadius: cornerRadius - 11 * scale
    )
    highlight.lineWidth = 5 * scale
    color(255, 255, 255, 0.13).setStroke()
    highlight.stroke()

    drawRoundedRectStroke(
        iconRect,
        radius: cornerRadius,
        color: color(0, 0, 0, 0.26),
        width: 5 * scale
    )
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

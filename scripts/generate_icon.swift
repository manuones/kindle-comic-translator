import Cocoa
import CoreGraphics

func renderIconPNG(size: Int) -> Data {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to create NSBitmapImageRep")
    }
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to create NSGraphicsContext")
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext

    // Outer inset matching macOS Big Sur+ icon grid (~9.5% margin)
    let margin = s * 0.095
    let cardRect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let cornerRadius = cardRect.width * 0.225

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.035, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)
    NSColor(calibratedRed: 0.14, green: 0.35, blue: 0.88, alpha: 1.0).setFill()
    bgPath.fill()
    ctx.restoreGState()

    // Gradient background inside squircle
    ctx.saveGState()
    bgPath.addClip()
    let colors = [
        NSColor(calibratedRed: 0.10, green: 0.22, blue: 0.62, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.19, green: 0.45, blue: 0.96, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.29, green: 0.63, blue: 1.00, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: cardRect.minX, y: cardRect.minY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.maxY),
            options: []
        )
    }

    // Subtle comic halftone dots in bottom-left corner
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.08).cgColor)
    let step = s * 0.048
    for row in 0..<7 {
        for col in 0..<7 {
            if row + col < 7 {
                let cx = cardRect.minX + s * 0.06 + CGFloat(col) * step
                let cy = cardRect.minY + s * 0.06 + CGFloat(row) * step
                let r = s * 0.012 * (1.0 - CGFloat(row + col) / 9.0)
                ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            }
        }
    }
    ctx.restoreGState()

    // Main comic speech bubble (white with crisp outline)
    let bubbleW = cardRect.width * 0.66
    let bubbleH = cardRect.height * 0.52
    let bubbleX = cardRect.midX - bubbleW / 2 - s * 0.015
    let bubbleY = cardRect.midY - bubbleH / 2 + s * 0.035
    let bubbleRect = CGRect(x: bubbleX, y: bubbleY, width: bubbleW, height: bubbleH)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.22).cgColor)

    let bubblePath = NSBezierPath(roundedRect: bubbleRect, xRadius: bubbleH * 0.30, yRadius: bubbleH * 0.30)
    // Speech bubble tail pointing bottom-left
    let tailPath = NSBezierPath()
    tailPath.move(to: CGPoint(x: bubbleRect.minX + bubbleW * 0.24, y: bubbleRect.minY + s * 0.02))
    tailPath.line(to: CGPoint(x: bubbleRect.minX + bubbleW * 0.14, y: bubbleRect.minY - s * 0.105))
    tailPath.line(to: CGPoint(x: bubbleRect.minX + bubbleW * 0.42, y: bubbleRect.minY + s * 0.02))
    tailPath.close()

    NSColor(calibratedWhite: 0.99, alpha: 1.0).setFill()
    bubblePath.fill()
    tailPath.fill()
    ctx.restoreGState()

    // Draw bold "译" glyph inside speech bubble
    let glyph = "译" as NSString
    let font = NSFont(name: "PingFangSC-Semibold", size: s * 0.27) ?? NSFont.systemFont(ofSize: s * 0.27, weight: .bold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor(calibratedRed: 0.11, green: 0.24, blue: 0.64, alpha: 1.0)
    ]
    let gSize = glyph.size(withAttributes: attrs)
    let gx = bubbleRect.midX - gSize.width / 2
    let gy = bubbleRect.midY - gSize.height / 2 + s * 0.008
    glyph.draw(at: CGPoint(x: gx, y: gy), withAttributes: attrs)

    // Amber accent pill badge "EN" at top-right of bubble
    let badgeW = s * 0.22
    let badgeH = s * 0.125
    let badgeRect = CGRect(
        x: bubbleRect.maxX - badgeW * 0.68,
        y: bubbleRect.maxY - badgeH * 0.58,
        width: badgeW,
        height: badgeH
    )
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.02, color: NSColor.black.withAlphaComponent(0.24).cgColor)
    let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: badgeH / 2, yRadius: badgeH / 2)
    NSColor(calibratedRed: 0.99, green: 0.65, blue: 0.12, alpha: 1.0).setFill()
    badgePath.fill()
    ctx.restoreGState()

    let enText = "EN" as NSString
    let enFont = NSFont.systemFont(ofSize: s * 0.072, weight: .heavy)
    let enAttrs: [NSAttributedString.Key: Any] = [
        .font: enFont,
        .foregroundColor: NSColor.white
    ]
    let enSize = enText.size(withAttributes: enAttrs)
    enText.draw(
        at: CGPoint(x: badgeRect.midX - enSize.width / 2, y: badgeRect.midY - enSize.height / 2),
        withAttributes: enAttrs
    )

    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    return png
}

let iconsetDir = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

let specs: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in specs {
    let png = renderIconPNG(size: spec.px)
    try! png.write(to: URL(fileURLWithPath: "\(iconsetDir)/\(spec.name)"))
}
print("Generated iconset in \(iconsetDir)")

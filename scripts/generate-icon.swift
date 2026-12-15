import AppKit
import Foundation

// Generates a crisp macOS squircle AppIcon.icns for KuLyric
let args = CommandLine.arguments
let outIcnsPath = args.count > 1 ? args[1] : "Resources/AppIcon.icns"
let tmpIconset = FileManager.default.temporaryDirectory.appendingPathComponent("KuLyric-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: tmpIconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpIconset) }

func renderIcon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()
    defer { img.unlockFocus() }

    guard let ctx = NSGraphicsContext.current?.cgContext else { return img }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Soft outer shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.025), blur: s * 0.05, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    ctx.addPath(path)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle and draw rich Kugou-inspired cyan-indigo gradient
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.05, green: 0.56, blue: 0.96, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.14, green: 0.25, blue: 0.78, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.07, green: 0.10, blue: 0.32, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.58, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Subtle radial top glow
    let glowColors = [
        NSColor(calibratedRed: 0.45, green: 0.88, blue: 1.0, alpha: 0.35).cgColor,
        NSColor(calibratedRed: 0.45, green: 0.88, blue: 1.0, alpha: 0.0).cgColor
    ] as CFArray
    if let rad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            rad,
            startCenter: CGPoint(x: rect.minX + rect.width * 0.28, y: rect.maxY - rect.height * 0.22),
            startRadius: 0,
            endCenter: CGPoint(x: rect.minX + rect.width * 0.28, y: rect.maxY - rect.height * 0.22),
            endRadius: rect.width * 0.62,
            options: []
        )
    }

    // Draw stylized lyric bars + vertical accent bar representing horizontal & vertical lyrics
    ctx.setLineCap(.round)
    let leftX = rect.minX + rect.width * 0.20
    let barH = rect.height * 0.075

    // Horizontal karaoke lyric line 1 (active cyan-white)
    let line1Rect = CGRect(x: leftX, y: rect.minY + rect.height * 0.62, width: rect.width * 0.44, height: barH)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.96).cgColor)
    ctx.addPath(CGPath(roundedRect: line1Rect, cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil))
    ctx.fillPath()

    // Horizontal lyric line 2 (swept highlight)
    let line2Full = CGRect(x: leftX, y: rect.minY + rect.height * 0.45, width: rect.width * 0.38, height: barH)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.32).cgColor)
    ctx.addPath(CGPath(roundedRect: line2Full, cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil))
    ctx.fillPath()

    let line2Active = CGRect(x: leftX, y: rect.minY + rect.height * 0.45, width: rect.width * 0.24, height: barH)
    ctx.setFillColor(NSColor(calibratedRed: 0.35, green: 0.88, blue: 1.0, alpha: 1.0).cgColor)
    ctx.addPath(CGPath(roundedRect: line2Active, cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil))
    ctx.fillPath()

    // Horizontal lyric line 3 (next line)
    let line3Rect = CGRect(x: leftX, y: rect.minY + rect.height * 0.28, width: rect.width * 0.30, height: barH)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.42).cgColor)
    ctx.addPath(CGPath(roundedRect: line3Rect, cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil))
    ctx.fillPath()

    // Vertical lyric scroll column on the right
    let vBarW = rect.width * 0.078
    let vBarX = rect.maxX - rect.width * 0.26
    let vBarFull = CGRect(x: vBarX, y: rect.minY + rect.height * 0.24, width: vBarW, height: rect.height * 0.52)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.28).cgColor)
    ctx.addPath(CGPath(roundedRect: vBarFull, cornerWidth: vBarW / 2, cornerHeight: vBarW / 2, transform: nil))
    ctx.fillPath()

    let vBarActive = CGRect(x: vBarX, y: rect.minY + rect.height * 0.44, width: vBarW, height: rect.height * 0.32)
    ctx.setFillColor(NSColor(calibratedRed: 0.45, green: 0.92, blue: 1.0, alpha: 1.0).cgColor)
    ctx.addPath(CGPath(roundedRect: vBarActive, cornerWidth: vBarW / 2, cornerHeight: vBarW / 2, transform: nil))
    ctx.fillPath()

    // Inner glass specular rim
    ctx.addPath(path)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    return img
}

let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, name) in sizes {
    let image = renderIcon(size: px)
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        continue
    }
    try png.write(to: tmpIconset.appendingPathComponent(name))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpIconset.path, "-o", outIcnsPath]
try proc.run()
proc.waitUntilExit()
if proc.terminationStatus != 0 {
    exit(proc.terminationStatus)
}
print("Generated \(outIcnsPath)")

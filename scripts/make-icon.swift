// Renders the app icons with CoreGraphics, so they can be regenerated and tweaked in code.
//
//   swift scripts/make-icon.swift
//
// Writes:
//   Sources/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png   (full bleed, iOS masks it)
//   Sources/macOS/Assets.xcassets/AppIcon.appiconset/icon_*.png        (squircle with margin and shadow)

import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments.first!)
    .deletingLastPathComponent().deletingLastPathComponent()

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

func linearGradient(_ ctx: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

/// Draws the artwork into a 1024×1024 coordinate space (origin bottom left).
func drawArtwork(_ ctx: CGContext, clip: CGPath) {
    // Background: deep blue diagonal gradient
    ctx.saveGState()
    ctx.addPath(clip)
    ctx.clip()
    linearGradient(ctx, [color(0x0B1E4A), color(0x1652B8), color(0x2E8BEF)],
                   from: CGPoint(x: 0, y: 1024), to: CGPoint(x: 1024, y: 0))

    // Soft light from the top
    let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                          colors: [color(0xFFFFFF, 0.18), color(0xFFFFFF, 0)] as CFArray, locations: nil)!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 980), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 980), endRadius: 620, options: [])

    // Monitor: stand
    ctx.setFillColor(color(0xDCE4F0))
    let neck = CGMutablePath()
    neck.move(to: CGPoint(x: 462, y: 300))
    neck.addLine(to: CGPoint(x: 562, y: 300))
    neck.addLine(to: CGPoint(x: 590, y: 222))
    neck.addLine(to: CGPoint(x: 434, y: 222))
    neck.closeSubpath()
    ctx.addPath(neck)
    ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: CGRect(x: 352, y: 196, width: 320, height: 40),
                       cornerWidth: 20, cornerHeight: 20, transform: nil))
    ctx.fillPath()

    // Monitor: body with shadow
    let body = CGRect(x: 172, y: 290, width: 680, height: 470)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: color(0x000000, 0.35))
    ctx.setFillColor(color(0xF4F7FB))
    ctx.addPath(CGPath(roundedRect: body, cornerWidth: 56, cornerHeight: 56, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    // Screen
    let screen = body.insetBy(dx: 30, dy: 30)
    let screenPath = CGPath(roundedRect: screen, cornerWidth: 30, cornerHeight: 30, transform: nil)
    ctx.saveGState()
    ctx.addPath(screenPath)
    ctx.clip()
    linearGradient(ctx, [color(0x0F2A5C), color(0x0B1530)],
                   from: CGPoint(x: screen.minX, y: screen.maxY), to: CGPoint(x: screen.maxX, y: screen.minY))
    // Remote desktop hint: two window outlines
    ctx.setFillColor(color(0x3FA9FF, 0.22))
    ctx.addPath(CGPath(roundedRect: CGRect(x: screen.minX + 50, y: screen.minY + 150, width: 300, height: 190),
                       cornerWidth: 18, cornerHeight: 18, transform: nil))
    ctx.fillPath()
    ctx.setFillColor(color(0x5EEAD4, 0.20))
    ctx.addPath(CGPath(roundedRect: CGRect(x: screen.minX + 250, y: screen.minY + 60, width: 300, height: 170),
                       cornerWidth: 18, cornerHeight: 18, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    // Mouse pointer on the screen
    let tip = CGPoint(x: 560, y: 610)
    let pointer = CGMutablePath()
    let points: [(CGFloat, CGFloat)] = [(0, 0), (0, -150), (36, -116), (64, -178), (92, -166),
                                        (64, -104), (112, -104)]
    pointer.move(to: tip)
    for p in points.dropFirst() {
        pointer.addLine(to: CGPoint(x: tip.x + p.0, y: tip.y + p.1))
    }
    pointer.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: color(0x000000, 0.45))
    ctx.setFillColor(color(0xFFFFFF))
    ctx.addPath(pointer)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.setStrokeColor(color(0x0B1530))
    ctx.setLineWidth(9)
    ctx.setLineJoin(.round)
    ctx.addPath(pointer)
    ctx.strokePath()

    // Power LED on the bezel
    ctx.setFillColor(color(0x34D399))
    ctx.fillEllipse(in: CGRect(x: body.midX - 9, y: body.minY + 6, width: 18, height: 18))

    ctx.restoreGState()
}

func render(size: Int, macStyle: Bool) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    if macStyle {
        // macOS icon grid: 824×824 rounded square centered, with drop shadow
        let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.35))
        ctx.setFillColor(color(0x0B1E4A))
        ctx.addPath(shape)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / 1024, y: rect.height / 1024)
        drawArtwork(ctx, clip: CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024),
                                      cornerWidth: 230, cornerHeight: 230, transform: nil))
        ctx.restoreGState()
    } else {
        drawArtwork(ctx, clip: CGPath(rect: CGRect(x: 0, y: 0, width: 1024, height: 1024), transform: nil))
    }
    return ctx.makeImage()!
}

func write(_ image: CGImage, to url: URL, opaque: Bool) {
    var image = image
    if opaque {
        // iOS app icons must not have an alpha channel
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        image = ctx.makeImage()!
    }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(url.path)") }
}

func writeContents(_ json: String, to dir: URL) {
    try! json.write(to: dir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

// iOS / iPadOS: one 1024 image, the system derives all sizes
let iosDir = root.appendingPathComponent("Sources/iOS/Assets.xcassets/AppIcon.appiconset")
write(render(size: 1024, macStyle: false), to: iosDir.appendingPathComponent("AppIcon-1024.png"), opaque: true)
writeContents("""
{
  "images" : [
    { "filename" : "AppIcon-1024.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
""", to: iosDir)

// macOS: classic size set
let macDir = root.appendingPathComponent("Sources/macOS/Assets.xcassets/AppIcon.appiconset")
var entries: [String] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        write(render(size: pixels, macStyle: true), to: macDir.appendingPathComponent(name), opaque: false)
        entries.append("""
            { "filename" : "\(name)", "idiom" : "mac", "scale" : "\(scale)x", "size" : "\(points)x\(points)" }
        """)
    }
}
writeContents("""
{
  "images" : [
\(entries.joined(separator: ",\n"))
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
""", to: macDir)

for dir in [iosDir.deletingLastPathComponent(), macDir.deletingLastPathComponent()] {
    writeContents(#"{ "info" : { "author" : "xcode", "version" : 1 } }"#, to: dir)
}
print("Icons written to \(iosDir.path) and \(macDir.path)")

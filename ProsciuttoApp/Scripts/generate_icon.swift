#!/usr/bin/env swift
//
// generate_icon.swift: Programmatically renders Prosciutto's macOS app icon —
// a warm prosciutto/Gmail red gradient squircle (edge-to-edge for macOS Tahoe+)
// with a layered crisp white mail envelope and crimson wax-seal badge.
//
// Usage: xcrun swift ProsciuttoApp/Scripts/generate_icon.swift [preview.png]
//

import AppKit

let canvas: CGFloat = 1024
let squircleRadius: CGFloat = canvas * 0.2237

func color(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
        green: CGFloat((hex >> 8) & 0xFF) / 255.0,
        blue: CGFloat(hex & 0xFF) / 255.0,
        alpha: alpha
    )
}

func renderIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()

    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    let scale = size / canvas
    ctx.scaleBy(x: scale, y: scale)

    // Full-bleed edge-to-edge squircle (macOS Tahoe+ icon geometry)
    let squircleRect = NSRect(x: 0, y: 0, width: canvas, height: canvas)
    let squircle = NSBezierPath(roundedRect: squircleRect, xRadius: squircleRadius, yRadius: squircleRadius)
    squircle.addClip()

    // Warm crimson / prosciutto red gradient background
    let bgGradient = NSGradient(colors: [
        color(0xF0544F),
        color(0xD93025),
        color(0x9A1B16)
    ])!
    bgGradient.draw(in: squircleRect, angle: -55)

    // Subtle top radial highlight
    let highlight = NSGradient(
        starting: color(0xFFFFFF, 0.22),
        ending: color(0xFFFFFF, 0.0)
    )!
    highlight.draw(
        fromCenter: NSPoint(x: canvas * 0.35, y: canvas * 0.82),
        radius: 0,
        toCenter: NSPoint(x: canvas * 0.35, y: canvas * 0.82),
        radius: canvas * 0.65,
        options: []
    )

    // Back stacked envelope card (unified multi-account motif)
    ctx.saveGState()
    let backShadow = NSShadow()
    backShadow.shadowOffset = NSSize(width: 0, height: -14)
    backShadow.shadowBlurRadius = 28
    backShadow.shadowColor = color(0x4A0B08, 0.35)
    backShadow.set()

    let backRect = NSRect(x: 205, y: 315, width: 614, height: 420)
    let backCard = NSBezierPath(roundedRect: backRect, xRadius: 48, yRadius: 48)
    color(0xFFF3F0, 0.88).setFill()
    backCard.fill()
    ctx.restoreGState()

    // Front main envelope body
    ctx.saveGState()
    let mainShadow = NSShadow()
    mainShadow.shadowOffset = NSSize(width: 0, height: -18)
    mainShadow.shadowBlurRadius = 36
    mainShadow.shadowColor = color(0x4A0B08, 0.42)
    mainShadow.set()

    let envRect = NSRect(x: 156, y: 235, width: 712, height: 472)
    let envPath = NSBezierPath(roundedRect: envRect, xRadius: 56, yRadius: 56)
    let envGradient = NSGradient(colors: [
        color(0xFFFFFF),
        color(0xFAF4F2)
    ])!
    envGradient.draw(in: envPath, angle: -90)
    ctx.restoreGState()

    // Clip to envelope for clean geometric folds
    ctx.saveGState()
    envPath.addClip()

    // Lower V-fold shading
    let bottomFold = NSBezierPath()
    bottomFold.move(to: NSPoint(x: envRect.minX, y: envRect.minY))
    bottomFold.line(to: NSPoint(x: envRect.midX, y: envRect.midY + 26))
    bottomFold.line(to: NSPoint(x: envRect.maxX, y: envRect.minY))
    bottomFold.close()
    color(0xF1E4E1, 0.9).setFill()
    bottomFold.fill()

    // Subtle fold crease lines
    color(0xE2CCC8, 0.85).setStroke()
    let leftCrease = NSBezierPath()
    leftCrease.lineWidth = 6
    leftCrease.move(to: NSPoint(x: envRect.minX + 16, y: envRect.minY + 16))
    leftCrease.line(to: NSPoint(x: envRect.midX, y: envRect.midY + 20))
    leftCrease.line(to: NSPoint(x: envRect.maxX - 16, y: envRect.minY + 16))
    leftCrease.stroke()

    // Top envelope flap with soft shadow
    ctx.saveGState()
    let flapShadow = NSShadow()
    flapShadow.shadowOffset = NSSize(width: 0, height: -10)
    flapShadow.shadowBlurRadius = 20
    flapShadow.shadowColor = color(0x8C1D18, 0.22)
    flapShadow.set()

    let flap = NSBezierPath()
    flap.move(to: NSPoint(x: envRect.minX - 10, y: envRect.maxY + 10))
    flap.line(to: NSPoint(x: envRect.maxX + 10, y: envRect.maxY + 10))
    flap.line(to: NSPoint(x: envRect.midX, y: envRect.midY - 34))
    flap.close()
    let flapGradient = NSGradient(colors: [
        color(0xFFFFFF),
        color(0xFCEEEB)
    ])!
    flapGradient.draw(in: flap, angle: -90)
    ctx.restoreGState()

    ctx.restoreGState()

    // Crimson circular seal badge at the flap tip
    ctx.saveGState()
    let sealShadow = NSShadow()
    sealShadow.shadowOffset = NSSize(width: 0, height: -8)
    sealShadow.shadowBlurRadius = 18
    sealShadow.shadowColor = color(0x6E120E, 0.35)
    sealShadow.set()

    let sealRadius: CGFloat = 68
    let sealCenter = NSPoint(x: envRect.midX, y: envRect.midY - 26)
    let sealRect = NSRect(
        x: sealCenter.x - sealRadius,
        y: sealCenter.y - sealRadius,
        width: sealRadius * 2,
        height: sealRadius * 2
    )
    let sealPath = NSBezierPath(ovalIn: sealRect)
    let sealGrad = NSGradient(colors: [color(0xEF5350), color(0xC62828)])!
    sealGrad.draw(in: sealPath, angle: -60)
    ctx.restoreGState()

    // Inner ring on seal
    let innerRing = NSBezierPath(ovalIn: sealRect.insetBy(dx: 12, dy: 12))
    innerRing.lineWidth = 5
    color(0xFFFFFF, 0.55).setStroke()
    innerRing.stroke()

    image.unlockFocus()
    return image
}

func savePNG(_ image: NSImage, to url: URL) throws {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "generate_icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try png.write(to: url)
}

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let appDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = appDir.appendingPathComponent("Sources/Prosciutto/Resources", isDirectory: true)
try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)

let tmpIconset = FileManager.default.temporaryDirectory.appendingPathComponent("Prosciutto.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: tmpIconset)
try FileManager.default.createDirectory(at: tmpIconset, withIntermediateDirectories: true)

let sizes: [(name: String, px: Int)] = [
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

for item in sizes {
    let img = renderIcon(size: CGFloat(item.px))
    try savePNG(img, to: tmpIconset.appendingPathComponent(item.name))
}

let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", tmpIconset.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fputs("error: iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(1)
}
print("✓ Wrote \(icnsURL.path)")

if CommandLine.arguments.count > 1 {
    let previewURL = URL(fileURLWithPath: CommandLine.arguments[1])
    try savePNG(renderIcon(size: 512), to: previewURL)
    print("✓ Wrote preview \(previewURL.path)")
}

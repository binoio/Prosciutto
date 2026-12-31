#!/usr/bin/env swift
//
// generate_icon.swift: Programmatically renders Prosciutto's macOS app icon —
// a marbled slice of Italian prosciutto ham folded into an envelope on a warm
// edge-to-edge macOS Tahoe squircle background.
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

func drawMarbling(in rect: NSRect, alpha: CGFloat = 0.55) {
    color(0xFFF6EE, alpha).setStroke()
    let ribbons: [(NSPoint, NSPoint, NSPoint, NSPoint, CGFloat)] = [
        (NSPoint(x: rect.minX + 30, y: rect.minY + rect.height * 0.78),
         NSPoint(x: rect.maxX - 40, y: rect.minY + rect.height * 0.62),
         NSPoint(x: rect.minX + rect.width * 0.32, y: rect.minY + rect.height * 0.90),
         NSPoint(x: rect.minX + rect.width * 0.66, y: rect.minY + rect.height * 0.50), 14),
        (NSPoint(x: rect.minX + 20, y: rect.minY + rect.height * 0.44),
         NSPoint(x: rect.maxX - 25, y: rect.minY + rect.height * 0.34),
         NSPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.56),
         NSPoint(x: rect.minX + rect.width * 0.70, y: rect.minY + rect.height * 0.22), 11),
        (NSPoint(x: rect.minX + 55, y: rect.minY + rect.height * 0.18),
         NSPoint(x: rect.maxX - 60, y: rect.minY + rect.height * 0.14),
         NSPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.28),
         NSPoint(x: rect.minX + rect.width * 0.68, y: rect.minY + rect.height * 0.06), 9),
        (NSPoint(x: rect.minX + 90, y: rect.minY + rect.height * 0.92),
         NSPoint(x: rect.maxX - 110, y: rect.minY + rect.height * 0.80),
         NSPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.74),
         NSPoint(x: rect.minX + rect.width * 0.62, y: rect.minY + rect.height * 0.92), 8)
    ]
    for (p0, p1, c1, c2, w) in ribbons {
        let path = NSBezierPath()
        path.lineWidth = w
        path.lineCapStyle = .round
        path.move(to: p0)
        path.curve(to: p1, controlPoint1: c1, controlPoint2: c2)
        path.stroke()
    }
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

    // Warm Italian butcher-paper / parchment background
    let bgGradient = NSGradient(colors: [
        color(0xFFF7EE),
        color(0xF5DFC6),
        color(0xE6BF97)
    ])!
    bgGradient.draw(in: squircleRect, angle: -55)

    // Subtle radial spotlight behind the envelope
    let glow = NSGradient(
        starting: color(0xFFFFFF, 0.55),
        ending: color(0xFFFFFF, 0.0)
    )!
    glow.draw(
        fromCenter: NSPoint(x: canvas * 0.48, y: canvas * 0.58),
        radius: 0,
        toCenter: NSPoint(x: canvas * 0.48, y: canvas * 0.58),
        radius: canvas * 0.58,
        options: []
    )

    // Envelope outer bounds (slightly organic prosciutto-slice envelope)
    let envRect = NSRect(x: 132, y: 236, width: 760, height: 540)
    let envPath = NSBezierPath(roundedRect: envRect, xRadius: 68, yRadius: 68)

    // Soft drop shadow under the folded prosciutto envelope
    ctx.saveGState()
    let dropShadow = NSShadow()
    dropShadow.shadowOffset = NSSize(width: 0, height: -20)
    dropShadow.shadowBlurRadius = 38
    dropShadow.shadowColor = color(0x6B2718, 0.34)
    dropShadow.set()

    // Outer cream fat rim of the prosciutto slice
    let fatOuterGrad = NSGradient(colors: [
        color(0xFFFDF8),
        color(0xF9EBDC),
        color(0xEED4BE)
    ])!
    fatOuterGrad.draw(in: envPath, angle: -85)
    ctx.restoreGState()

    // Crisp warm cured-rind outline around the fat border
    color(0xB85C46, 0.45).setStroke()
    envPath.lineWidth = 7
    envPath.stroke()

    // Inner cured prosciutto meat body
    let meatRect = envRect.insetBy(dx: 24, dy: 24)
    let meatPath = NSBezierPath(roundedRect: meatRect, xRadius: 50, yRadius: 50)

    ctx.saveGState()
    meatPath.addClip()

    // Base cured prosciutto rose-crimson gradient
    let baseMeatGrad = NSGradient(colors: [
        color(0xE25B5E),
        color(0xC93A43),
        color(0xA42731)
    ])!
    baseMeatGrad.draw(in: meatRect, angle: -75)
    drawMarbling(in: meatRect, alpha: 0.46)

    // Left & right inward envelope side folds (slightly darker cured tone)
    let leftFold = NSBezierPath()
    leftFold.move(to: NSPoint(x: meatRect.minX - 10, y: meatRect.maxY + 10))
    leftFold.line(to: NSPoint(x: meatRect.midX - 18, y: meatRect.midY))
    leftFold.line(to: NSPoint(x: meatRect.minX - 10, y: meatRect.minY - 10))
    leftFold.close()
    color(0x8D1D27, 0.24).setFill()
    leftFold.fill()

    let rightFold = NSBezierPath()
    rightFold.move(to: NSPoint(x: meatRect.maxX + 10, y: meatRect.maxY + 10))
    rightFold.line(to: NSPoint(x: meatRect.midX + 18, y: meatRect.midY))
    rightFold.line(to: NSPoint(x: meatRect.maxX + 10, y: meatRect.minY - 10))
    rightFold.close()
    color(0x8D1D27, 0.24).setFill()
    rightFold.fill()

    // Bottom folded prosciutto triangle
    let bottomFold = NSBezierPath()
    bottomFold.move(to: NSPoint(x: meatRect.minX - 12, y: meatRect.minY - 12))
    bottomFold.line(to: NSPoint(x: meatRect.midX, y: meatRect.midY + 42))
    bottomFold.line(to: NSPoint(x: meatRect.maxX + 12, y: meatRect.minY - 12))
    bottomFold.close()

    ctx.saveGState()
    let bottomShadow = NSShadow()
    bottomShadow.shadowOffset = NSSize(width: 0, height: 8)
    bottomShadow.shadowBlurRadius = 18
    bottomShadow.shadowColor = color(0x5E1219, 0.30)
    bottomShadow.set()
    let bottomMeatGrad = NSGradient(colors: [
        color(0xDB5157),
        color(0xBA313B)
    ])!
    bottomMeatGrad.draw(in: bottomFold, angle: -90)
    ctx.restoreGState()

    // Delicate cream fat-edge trim along the bottom V-fold crease
    ctx.saveGState()
    bottomFold.addClip()
    drawMarbling(in: NSRect(x: meatRect.minX, y: meatRect.minY, width: meatRect.width, height: meatRect.height * 0.65), alpha: 0.42)
    ctx.restoreGState()

    let bottomCrease = NSBezierPath()
    bottomCrease.lineWidth = 10
    bottomCrease.lineCapStyle = .round
    bottomCrease.lineJoinStyle = .round
    bottomCrease.move(to: NSPoint(x: meatRect.minX + 10, y: meatRect.minY + 10))
    bottomCrease.line(to: NSPoint(x: meatRect.midX, y: meatRect.midY + 38))
    bottomCrease.line(to: NSPoint(x: meatRect.maxX - 10, y: meatRect.minY + 10))
    color(0xFCEFE3, 0.78).setStroke()
    bottomCrease.stroke()

    // Top folded prosciutto triangular flap with soft cast shadow
    let topFlap = NSBezierPath()
    topFlap.move(to: NSPoint(x: meatRect.minX - 16, y: meatRect.maxY + 16))
    topFlap.line(to: NSPoint(x: meatRect.maxX + 16, y: meatRect.maxY + 16))
    topFlap.line(to: NSPoint(x: meatRect.midX, y: meatRect.midY - 46))
    topFlap.close()

    ctx.saveGState()
    let flapShadow = NSShadow()
    flapShadow.shadowOffset = NSSize(width: 0, height: -14)
    flapShadow.shadowBlurRadius = 26
    flapShadow.shadowColor = color(0x520D14, 0.42)
    flapShadow.set()

    let flapMeatGrad = NSGradient(colors: [
        color(0xEE6D70),
        color(0xD2444C),
        color(0xB52D37)
    ])!
    flapMeatGrad.draw(in: topFlap, angle: -90)
    ctx.restoreGState()

    // Marbling ribbons inside the top prosciutto flap
    ctx.saveGState()
    topFlap.addClip()
    drawMarbling(in: NSRect(x: meatRect.minX + 20, y: meatRect.midY - 40, width: meatRect.width - 40, height: meatRect.height * 0.62), alpha: 0.56)

    // Soft glossy cured sheen on top flap
    let sheen = NSGradient(
        starting: color(0xFFFFFF, 0.24),
        ending: color(0xFFFFFF, 0.0)
    )!
    sheen.draw(
        fromCenter: NSPoint(x: meatRect.midX - 60, y: meatRect.maxY - 60),
        radius: 0,
        toCenter: NSPoint(x: meatRect.midX - 60, y: meatRect.maxY - 60),
        radius: 260,
        options: []
    )
    ctx.restoreGState()

    // Signature cream fat-rim edge along the top flap V-fold
    let flapEdge = NSBezierPath()
    flapEdge.lineWidth = 14
    flapEdge.lineCapStyle = .round
    flapEdge.lineJoinStyle = .round
    flapEdge.move(to: NSPoint(x: meatRect.minX + 4, y: meatRect.maxY - 4))
    flapEdge.line(to: NSPoint(x: meatRect.midX, y: meatRect.midY - 44))
    flapEdge.line(to: NSPoint(x: meatRect.maxX - 4, y: meatRect.maxY - 4))
    color(0xFFF6EC, 0.92).setStroke()
    flapEdge.stroke()

    ctx.restoreGState()

    // Parma-style gold wax seal at the flap tip
    ctx.saveGState()
    let sealShadow = NSShadow()
    sealShadow.shadowOffset = NSSize(width: 0, height: -8)
    sealShadow.shadowBlurRadius = 18
    sealShadow.shadowColor = color(0x52180A, 0.38)
    sealShadow.set()

    let sealRadius: CGFloat = 58
    let sealCenter = NSPoint(x: meatRect.midX, y: meatRect.midY - 42)
    let sealRect = NSRect(
        x: sealCenter.x - sealRadius,
        y: sealCenter.y - sealRadius,
        width: sealRadius * 2,
        height: sealRadius * 2
    )
    let sealPath = NSBezierPath(ovalIn: sealRect)
    let sealGrad = NSGradient(colors: [
        color(0xFFE07D),
        color(0xE0A82E),
        color(0xB87E14)
    ])!
    sealGrad.draw(in: sealPath, angle: -65)
    ctx.restoreGState()

    let innerSealRing = NSBezierPath(ovalIn: sealRect.insetBy(dx: 11, dy: 11))
    innerSealRing.lineWidth = 4.5
    color(0xFFF8E1, 0.72).setStroke()
    innerSealRing.stroke()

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

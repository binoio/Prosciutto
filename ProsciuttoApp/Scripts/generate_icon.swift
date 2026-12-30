#!/usr/bin/env swift
//
// generate_icon.swift: Programmatically renders Prosciutto's macOS app icon —
// a stylized bone-in Italian prosciutto crudo ham on a warm edge-to-edge
// macOS Tahoe squircle background.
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

    // Warm Italian terracotta / butcher-paper gradient background
    let bgGradient = NSGradient(colors: [
        color(0xFFF6EB),
        color(0xF6E1C8),
        color(0xE8C4A0)
    ])!
    bgGradient.draw(in: squircleRect, angle: -55)

    // Subtle warm radial spotlight behind the ham
    let glow = NSGradient(
        starting: color(0xFFFFFF, 0.55),
        ending: color(0xFFFFFF, 0.0)
    )!
    glow.draw(
        fromCenter: NSPoint(x: canvas * 0.46, y: canvas * 0.58),
        radius: 0,
        toCenter: NSPoint(x: canvas * 0.46, y: canvas * 0.58),
        radius: canvas * 0.55,
        options: []
    )

    // Subtle wooden cutting-board ring accent
    ctx.saveGState()
    let boardShadow = NSShadow()
    boardShadow.shadowOffset = NSSize(width: 0, height: -18)
    boardShadow.shadowBlurRadius = 38
    boardShadow.shadowColor = color(0x6D3B1A, 0.28)
    boardShadow.set()

    // Rotate the prosciutto leg diagonally (~34 degrees) so it fills the icon dynamically
    ctx.translateBy(x: canvas * 0.50, y: canvas * 0.50)
    ctx.rotate(by: -0.58) // ~ -33 deg: plump cut end lower-left, shank/bone upper-right

    // 1. Projecting shank bone (right side) with smooth rounded condyle knobs
    let boneShaft = NSBezierPath(roundedRect: NSRect(x: 185, y: -26, width: 170, height: 52), xRadius: 16, yRadius: 16)
    let topKnob = NSBezierPath(ovalIn: NSRect(x: 326, y: -4, width: 62, height: 58))
    let bottomKnob = NSBezierPath(ovalIn: NSRect(x: 326, y: -54, width: 62, height: 58))

    let boneGrad = NSGradient(colors: [
        color(0xFFFDF8),
        color(0xEFE3D0),
        color(0xD8C4A8)
    ])!
    for part in [boneShaft, topKnob, bottomKnob] {
        boneGrad.draw(in: part, angle: -90)
    }
    // Subtle shading around bone perimeter
    color(0xC2AB8C, 0.55).setStroke()
    for part in [topKnob, bottomKnob] {
        part.lineWidth = 4
        part.stroke()
    }

    // 2. Main cured prosciutto ham leg body (teardrop / pear silhouette)
    let hamBody = NSBezierPath()
    hamBody.move(to: NSPoint(x: 245, y: 42))
    hamBody.curve(
        to: NSPoint(x: -185, y: 198),
        controlPoint1: NSPoint(x: 140, y: 120),
        controlPoint2: NSPoint(x: -40, y: 228)
    )
    hamBody.curve(
        to: NSPoint(x: -325, y: 0),
        controlPoint1: NSPoint(x: -290, y: 175),
        controlPoint2: NSPoint(x: -335, y: 95)
    )
    hamBody.curve(
        to: NSPoint(x: -185, y: -198),
        controlPoint1: NSPoint(x: -335, y: -95),
        controlPoint2: NSPoint(x: -290, y: -175)
    )
    hamBody.curve(
        to: NSPoint(x: 245, y: -42),
        controlPoint1: NSPoint(x: -40, y: -228),
        controlPoint2: NSPoint(x: 140, y: -120)
    )
    hamBody.curve(
        to: NSPoint(x: 245, y: 42),
        controlPoint1: NSPoint(x: 270, y: -22),
        controlPoint2: NSPoint(x: 270, y: 22)
    )
    hamBody.close()

    // Outer cured skin / golden-brown rind gradient
    let rindGrad = NSGradient(colors: [
        color(0xC86B3C),
        color(0x9E4423),
        color(0x6E2914)
    ])!
    rindGrad.draw(in: hamBody, angle: -90)
    ctx.restoreGState()

    // Re-apply transform without drop shadow for crisp internal details
    ctx.saveGState()
    ctx.translateBy(x: canvas * 0.50, y: canvas * 0.50)
    ctx.rotate(by: -0.58)

    // Clip to ham body for subtle top specular highlight & Italian twine tie
    ctx.saveGState()
    hamBody.addClip()

    let rindHighlight = NSGradient(
        starting: color(0xFFDFC4, 0.35),
        ending: color(0xFFDFC4, 0.0)
    )!
    rindHighlight.draw(
        fromCenter: NSPoint(x: -20, y: 145),
        radius: 0,
        toCenter: NSPoint(x: -20, y: 145),
        radius: 230,
        options: []
    )

    // Classic butcher twine band near the shank
    let twine = NSBezierPath()
    twine.lineWidth = 14
    twine.move(to: NSPoint(x: 170, y: -110))
    twine.curve(to: NSPoint(x: 170, y: 110), controlPoint1: NSPoint(x: 192, y: -35), controlPoint2: NSPoint(x: 192, y: 35))
    color(0xF5E6D0, 0.92).setStroke()
    twine.stroke()

    let twine2 = NSBezierPath()
    twine2.lineWidth = 10
    twine2.move(to: NSPoint(x: 196, y: -95))
    twine2.curve(to: NSPoint(x: 196, y: 95), controlPoint1: NSPoint(x: 214, y: -30), controlPoint2: NSPoint(x: 214, y: 30))
    color(0xE8D3B5, 0.85).setStroke()
    twine2.stroke()
    ctx.restoreGState()

    // 3. Sliced cross-section face on the plump left end (shows signature prosciutto fat rim + ruby meat)
    let faceRect = NSRect(x: -332, y: -186, width: 236, height: 372)
    let fatRim = NSBezierPath(ovalIn: faceRect)
    let fatGrad = NSGradient(colors: [
        color(0xFFFDF7),
        color(0xFAECE0),
        color(0xF1D9C5)
    ])!
    fatGrad.draw(in: fatRim, angle: -80)
    color(0xA64B2A, 0.55).setStroke()
    fatRim.lineWidth = 7
    fatRim.stroke()

    // Inner cured rose-red prosciutto meat face
    let meatRect = faceRect.insetBy(dx: 24, dy: 28)
    let meatPath = NSBezierPath(ovalIn: meatRect)
    let meatGrad = NSGradient(colors: [
        color(0xE5585B),
        color(0xC9363D),
        color(0x9E212B)
    ])!
    meatGrad.draw(in: meatPath, angle: -70)

    // Delicate white intramuscular marbling veins inside the meat face
    ctx.saveGState()
    meatPath.addClip()
    color(0xFFF4EA, 0.62).setStroke()

    let veins: [(NSPoint, NSPoint, NSPoint, NSPoint, CGFloat)] = [
        (NSPoint(x: -290, y: 95), NSPoint(x: -145, y: 55), NSPoint(x: -245, y: 98), NSPoint(x: -185, y: 40), 7),
        (NSPoint(x: -305, y: -18), NSPoint(x: -130, y: -62), NSPoint(x: -240, y: 5), NSPoint(x: -180, y: -78), 6),
        (NSPoint(x: -265, y: -115), NSPoint(x: -155, y: -110), NSPoint(x: -225, y: -88), NSPoint(x: -190, y: -130), 5),
        (NSPoint(x: -255, y: 128), NSPoint(x: -168, y: 112), NSPoint(x: -220, y: 110), NSPoint(x: -195, y: 125), 4.5)
    ]
    for (start, end, cp1, cp2, width) in veins {
        let vein = NSBezierPath()
        vein.lineWidth = width
        vein.lineCapStyle = .round
        vein.move(to: start)
        vein.curve(to: end, controlPoint1: cp1, controlPoint2: cp2)
        vein.stroke()
    }

    // Subtle sheen on the sliced face
    let meatSheen = NSGradient(
        starting: color(0xFFFFFF, 0.20),
        ending: color(0xFFFFFF, 0.0)
    )!
    meatSheen.draw(
        fromCenter: NSPoint(x: -245, y: 75),
        radius: 0,
        toCenter: NSPoint(x: -245, y: 75),
        radius: 135,
        options: []
    )
    ctx.restoreGState()

    // 4. Center femur bone cross-section inside the meat face
    let marrowOuter = NSBezierPath(ovalIn: NSRect(x: -246, y: -38, width: 64, height: 76))
    color(0xFFF9EE).setFill()
    marrowOuter.fill()
    color(0xE2CCB5).setStroke()
    marrowOuter.lineWidth = 4
    marrowOuter.stroke()

    let marrowInner = NSBezierPath(ovalIn: NSRect(x: -230, y: -18, width: 32, height: 36))
    color(0xC67E68, 0.65).setFill()
    marrowInner.fill()

    // 5. Small Parma-style gold crown/tag seal on the shank
    let tagRect = NSRect(x: 92, y: -28, width: 52, height: 56)
    let tagPath = NSBezierPath(roundedRect: tagRect, xRadius: 12, yRadius: 12)
    let tagGrad = NSGradient(colors: [color(0xFFD54F), color(0xD49B1A)])!
    tagGrad.draw(in: tagPath, angle: -60)
    color(0x8D5E08, 0.6).setStroke()
    tagPath.lineWidth = 3
    tagPath.stroke()

    ctx.restoreGState()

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

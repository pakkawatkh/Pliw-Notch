#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a crisp Apple-style frosted-glass AppIcon.icns for Pliw Notch
// with the unified Pliw App ("P.") bottom-right corner badge.
let args = CommandLine.arguments
let outPath = args.count > 1 ? args[1] : "Resources/AppIcon.icns"
let previewPngPath = args.count > 2 ? args[2] : nil

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // 1. Standard macOS squircle (84% of canvas, centered) with soft drop shadow
    let innerSize = s * 0.84
    let inset = (s - innerSize) * 0.5
    let cardRect = CGRect(x: inset, y: inset, width: innerSize, height: innerSize)
    let cardRadius = innerSize * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.014),
        blur: s * 0.028,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.22)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(red: 0.09, green: 0.16, blue: 0.36, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Signature Pliw Notch Gradient: Electric Sky -> Royal Sapphire -> Deep Midnight
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1.0), // #38BDF8 luminous sky top-left
        CGColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1.0), // #2563EB royal blue center
        CGColor(red: 0.06, green: 0.09, blue: 0.20, alpha: 1.0)  // #0F1733 deep midnight bottom-right
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.50, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // Soft top-left specular radial glow
    let glowColors = [
        CGColor(red: 0.82, green: 0.96, blue: 1.0, alpha: 0.38),
        CGColor(red: 0.82, green: 0.96, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: cardRect.minX + innerSize * 0.25, y: cardRect.maxY - innerSize * 0.18),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.minX + innerSize * 0.25, y: cardRect.maxY - innerSize * 0.18),
            endRadius: innerSize * 0.68,
            options: []
        )
    }

    // 3. Centerpiece: Hardware Notch Pill at top edge + Frosted Floating Drawer below it
    // Hardware notch silhouette fused cleanly to top edge of squircle
    let notchW = innerSize * 0.42
    let notchH = innerSize * 0.13
    let notchRect = CGRect(
        x: cardRect.midX - notchW / 2,
        y: cardRect.maxY - notchH + innerSize * 0.02,
        width: notchW,
        height: notchH + innerSize * 0.04
    )
    let notchPath = CGPath(roundedRect: notchRect, cornerWidth: innerSize * 0.06, cornerHeight: innerSize * 0.06, transform: nil)
    ctx.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 0.96))
    ctx.addPath(notchPath)
    ctx.fillPath()

    // Subtle camera lens dot inside notch
    let camR = innerSize * 0.022
    let camRect = CGRect(x: cardRect.midX - camR, y: cardRect.maxY - notchH * 0.56 - camR, width: camR * 2, height: camR * 2)
    ctx.setFillColor(CGColor(red: 0.25, green: 0.55, blue: 0.95, alpha: 0.55))
    ctx.fillEllipse(in: camRect)

    ctx.restoreGState()

    // Frosted-glass floating drawer card hovering below the notch
    let drawerW = innerSize * 0.66
    let drawerH = innerSize * 0.46
    let drawerRect = CGRect(
        x: cardRect.midX - drawerW / 2,
        y: cardRect.midY - drawerH * 0.56,
        width: drawerW,
        height: drawerH
    )
    let drawerR = innerSize * 0.10
    let drawerPath = CGPath(roundedRect: drawerRect, cornerWidth: drawerR, cornerHeight: drawerR, transform: nil)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.02),
        blur: s * 0.04,
        color: CGColor(red: 0.02, green: 0.06, blue: 0.18, alpha: 0.40)
    )
    ctx.addPath(drawerPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(drawerPath)
    ctx.clip()
    let drawerCols = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96),
        CGColor(red: 0.86, green: 0.94, blue: 1.0, alpha: 0.84)
    ] as CFArray
    if let dg = CGGradient(colorsSpace: colorSpace, colors: drawerCols, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            dg,
            start: CGPoint(x: drawerRect.midX, y: drawerRect.maxY),
            end: CGPoint(x: drawerRect.midX, y: drawerRect.minY),
            options: []
        )
    }

    // Minimal frosted folder/file tiles inside drawer
    let tilePad = drawerW * 0.11
    let tileGap = drawerW * 0.07
    let tileW = (drawerW - tilePad * 2 - tileGap * 2) / 3.0
    let tileH = drawerH * 0.42
    let tileY = drawerRect.minY + drawerH * 0.22
    for i in 0..<3 {
        let tx = drawerRect.minX + tilePad + CGFloat(i) * (tileW + tileGap)
        let tRect = CGRect(x: tx, y: tileY, width: tileW, height: tileH)
        let tPath = CGPath(roundedRect: tRect, cornerWidth: innerSize * 0.032, cornerHeight: innerSize * 0.032, transform: nil)
        ctx.setFillColor(CGColor(red: 0.15, green: 0.42, blue: 0.90, alpha: i == 0 ? 0.88 : (i == 1 ? 0.56 : 0.34)))
        ctx.addPath(tPath)
        ctx.fillPath()
    }

    // Tiny header drag pill inside floating drawer
    let gripW = drawerW * 0.24
    let gripH = max(2.0, drawerH * 0.065)
    let gripRect = CGRect(
        x: drawerRect.midX - gripW / 2,
        y: drawerRect.maxY - drawerH * 0.18,
        width: gripW,
        height: gripH
    )
    let gripPath = CGPath(roundedRect: gripRect, cornerWidth: gripH / 2, cornerHeight: gripH / 2, transform: nil)
    ctx.setFillColor(CGColor(red: 0.12, green: 0.24, blue: 0.48, alpha: 0.36))
    ctx.addPath(gripPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp rim on floating drawer
    ctx.saveGState()
    ctx.addPath(drawerPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.90))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle inner rim highlight on squircle
    ctx.saveGState()
    let rimPath = CGPath(
        roundedRect: cardRect.insetBy(dx: s * 0.005, dy: s * 0.005),
        cornerWidth: cardRadius * 0.98,
        cornerHeight: cardRadius * 0.98,
        transform: nil
    )
    ctx.addPath(rimPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()
    ctx.restoreGState()

    // 4. Unified Pliw App ("P.") bottom-right corner badge (26% size, 0.05 inset)
    let badgeSize = s * 0.26
    let badgeInset = s * 0.05
    let badgeRect = CGRect(
        x: s - badgeInset - badgeSize,
        y: badgeInset,
        width: badgeSize,
        height: badgeSize
    )
    let badgeCorner = badgeSize * 0.25
    let borderW = max(2.0, badgeSize * 0.065)

    ctx.saveGState()
    let ringRect = badgeRect.insetBy(dx: -borderW * 0.5, dy: -borderW * 0.5)
    let ringPath = CGPath(
        roundedRect: ringRect,
        cornerWidth: badgeCorner + borderW * 0.35,
        cornerHeight: badgeCorner + borderW * 0.35,
        transform: nil
    )
    ctx.setShadow(
        offset: CGSize(width: 0, height: -badgeSize * 0.045),
        blur: badgeSize * 0.12,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.42)
    )
    ctx.addPath(ringPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: badgeCorner, cornerHeight: badgeCorner, transform: nil)
    ctx.addPath(badgePath)
    ctx.clip()
    let badgeGradCols = [
        CGColor(red: 0x2c / 255.0, green: 0x2c / 255.0, blue: 0x2e / 255.0, alpha: 1.0),
        CGColor(red: 0x14 / 255.0, green: 0x14 / 255.0, blue: 0x16 / 255.0, alpha: 1.0)
    ] as CFArray
    if let bg = CGGradient(colorsSpace: colorSpace, colors: badgeGradCols, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bg,
            start: CGPoint(x: badgeRect.midX, y: badgeRect.maxY),
            end: CGPoint(x: badgeRect.midX, y: badgeRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    ctx.saveGState()
    let bRim = CGPath(
        roundedRect: badgeRect.insetBy(dx: badgeSize * 0.015, dy: badgeSize * 0.015),
        cornerWidth: badgeCorner * 0.94,
        cornerHeight: badgeCorner * 0.94,
        transform: nil
    )
    ctx.addPath(bRim)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(max(1.0, badgeSize * 0.02))
    ctx.strokePath()
    ctx.restoreGState()

    func mapPt(_ svgX: CGFloat, _ svgY: CGFloat) -> CGPoint {
        CGPoint(
            x: badgeRect.minX + (svgX / 64.0) * badgeSize,
            y: badgeRect.minY + (1.0 - svgY / 64.0) * badgeSize
        )
    }
    ctx.saveGState()
    let accentColor = CGColor(red: 0xa1 / 255.0, green: 0xa1 / 255.0, blue: 0xa6 / 255.0, alpha: 1.0)
    let primaryColor = CGColor(red: 0xf5 / 255.0, green: 0xf5 / 255.0, blue: 0xf7 / 255.0, alpha: 1.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    if size >= 32 {
        let center = mapPt(32.0, 32.0)
        let orbitR = badgeSize * (21.5 / 64.0)
        ctx.setStrokeColor(accentColor)
        ctx.setFillColor(accentColor)
        ctx.setLineWidth(max(1.0, badgeSize * (3.0 / 64.0)))
        ctx.beginPath()
        ctx.addArc(center: center, radius: orbitR, startAngle: 138 * .pi / 180, endAngle: -56 * .pi / 180, clockwise: false)
        ctx.strokePath()
        ctx.beginPath()
        ctx.addArc(center: center, radius: orbitR, startAngle: 22 * .pi / 180, endAngle: -34 * .pi / 180, clockwise: true)
        ctx.strokePath()
        let dotC = mapPt(47.2, 16.8)
        let dotR = badgeSize * (2.3 / 64.0)
        ctx.fillEllipse(in: CGRect(x: dotC.x - dotR, y: dotC.y - dotR, width: dotR * 2, height: dotR * 2))
    }

    let pPath = CGMutablePath()
    pPath.move(to: mapPt(18.6, 41.1))
    pPath.addLine(to: mapPt(22.4, 22.9))
    pPath.addLine(to: mapPt(28.8, 22.9))
    pPath.addCurve(to: mapPt(33.6, 28.2), control1: mapPt(32.3, 22.9), control2: mapPt(34.3, 25.0))
    pPath.addCurve(to: mapPt(26.8, 33.4), control1: mapPt(33.0, 31.5), control2: mapPt(30.3, 33.4))
    pPath.addLine(to: mapPt(22.9, 33.4))

    let wPath = CGMutablePath()
    wPath.move(to: mapPt(31.2, 22.9))
    wPath.addLine(to: mapPt(34.1, 41.1))
    wPath.addLine(to: mapPt(39.0, 29.1))
    wPath.addLine(to: mapPt(42.4, 41.1))
    wPath.addLine(to: mapPt(46.7, 22.9))

    ctx.setStrokeColor(primaryColor)
    ctx.setLineWidth(max(1.2, badgeSize * (3.9 / 64.0)))
    ctx.addPath(pPath)
    ctx.strokePath()
    ctx.addPath(wPath)
    ctx.strokePath()
    ctx.restoreGState()

    guard let cgImg = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImg)
    return rep.representation(using: .png, properties: [:])
}

let tmpIconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("PliwNotch.iconset")
try? FileManager.default.removeItem(at: tmpIconset)
try FileManager.default.createDirectory(at: tmpIconset, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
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

for (name, px) in specs {
    if let png = renderIcon(size: px) {
        try png.write(to: tmpIconset.appendingPathComponent(name))
        if px == 512, let previewPngPath = previewPngPath {
            try png.write(to: URL(fileURLWithPath: previewPngPath))
        }
    }
}

let outURL = URL(fileURLWithPath: outPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpIconset.path, "-o", outURL.path]
try proc.run()
proc.waitUntilExit()
try? FileManager.default.removeItem(at: tmpIconset)

if proc.terminationStatus == 0 {
    print("✅ Generated icon at \(outURL.path)")
} else {
    fputs("❌ iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}

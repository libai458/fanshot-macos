#!/usr/bin/env swift
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}
let outputDir = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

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

    // Transparent canvas with macOS-style inset rounded square
    let pad = s * 0.08
    let cardRect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let corner = s * 0.21
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.04, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    ctx.addPath(cardPath)
    ctx.setFillColor(NSColor(srgbRed: 0.08, green: 0.14, blue: 0.28, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient background inside rounded rect
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let colors = [
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1).cgColor,
        NSColor(srgbRed: 0.22, green: 0.27, blue: 0.88, alpha: 1).cgColor,
        NSColor(srgbRed: 0.10, green: 0.12, blue: 0.32, alpha: 1).cgColor
    ] as CFArray
    let locations: [CGFloat] = [0.0, 0.55, 1.0]
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // Soft radial highlight glow
    let glowColors = [
        NSColor(srgbRed: 0.45, green: 0.86, blue: 1.00, alpha: 0.45).cgColor,
        NSColor(srgbRed: 0.45, green: 0.86, blue: 1.00, alpha: 0.0).cgColor
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0, 1]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: s * 0.36, y: s * 0.72),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.36, y: s * 0.72),
            endRadius: s * 0.45,
            options: []
        )
    }

    // Crisp viewfinder corner brackets
    let bracketInset = s * 0.25
    let bx0 = bracketInset, by0 = bracketInset
    let bx1 = s - bracketInset, by1 = s - bracketInset
    let blen = s * 0.14
    let br = s * 0.035

    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(max(1.5, s * 0.058))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Bottom-left
    ctx.move(to: CGPoint(x: bx0, y: by0 + blen))
    ctx.addArc(tangent1End: CGPoint(x: bx0, y: by0), tangent2End: CGPoint(x: bx0 + blen, y: by0), radius: br)
    ctx.addLine(to: CGPoint(x: bx0 + blen, y: by0))

    // Bottom-right
    ctx.move(to: CGPoint(x: bx1 - blen, y: by0))
    ctx.addArc(tangent1End: CGPoint(x: bx1, y: by0), tangent2End: CGPoint(x: bx1, y: by0 + blen), radius: br)
    ctx.addLine(to: CGPoint(x: bx1, y: by0 + blen))

    // Top-right
    ctx.move(to: CGPoint(x: bx1, y: by1 - blen))
    ctx.addArc(tangent1End: CGPoint(x: bx1, y: by1), tangent2End: CGPoint(x: bx1 - blen, y: by1), radius: br)
    ctx.addLine(to: CGPoint(x: bx1 - blen, y: by1))

    // Top-left
    ctx.move(to: CGPoint(x: bx0 + blen, y: by1))
    ctx.addArc(tangent1End: CGPoint(x: bx0, y: by1), tangent2End: CGPoint(x: bx0, y: by1 - blen), radius: br)
    ctx.addLine(to: CGPoint(x: bx0, y: by1 - blen))
    ctx.strokePath()

    // Center aperture circle + subtle accent dot
    let center = CGPoint(x: s / 2, y: s / 2)
    let rOuter = s * 0.145
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
    ctx.setLineWidth(max(1.2, s * 0.042))
    ctx.strokeEllipse(in: CGRect(x: center.x - rOuter, y: center.y - rOuter, width: rOuter * 2, height: rOuter * 2))

    let rInner = s * 0.055
    ctx.setFillColor(NSColor(srgbRed: 0.35, green: 0.90, blue: 1.00, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: center.x - rInner, y: center.y - rInner, width: rInner * 2, height: rInner * 2))

    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])
}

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

for (name, size) in specs {
    if let data = renderIcon(size: size) {
        try data.write(to: outputDir.appendingPathComponent(name))
    }
}

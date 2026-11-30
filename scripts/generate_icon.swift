#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

/// Generates an original AppIcon.icns for LaunchGrid using pure CoreGraphics.
/// Usage: swift scripts/generate_icon.swift <output_icns_path>

func drawIcon(pixelSize: Int) -> NSBitmapImageRep? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        return nil
    }

    let size = CGFloat(pixelSize)
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // macOS icon safe inset (~10% padding for standard Dock silhouette)
    let inset = size * 0.085
    let cardRect = CGRect(
        x: inset,
        y: inset,
        width: size - inset * 2,
        height: size - inset * 2
    )
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(
        roundedRect: cardRect,
        cornerWidth: cornerRadius,
        cornerHeight: cornerRadius,
        transform: nil
    )

    // Soft outer shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.02),
        blur: size * 0.045,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.10, blue: 0.18, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Background deep gradient
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.16, green: 0.20, blue: 0.34, alpha: 1.0),
        CGColor(red: 0.09, green: 0.11, blue: 0.21, alpha: 1.0),
        CGColor(red: 0.06, green: 0.07, blue: 0.14, alpha: 1.0)
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.minY),
            options: []
        )
    }

    // Subtle radial ambient glow in top-left
    let glowColors = [
        CGColor(red: 0.42, green: 0.56, blue: 1.0, alpha: 0.22),
        CGColor(red: 0.42, green: 0.56, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.25, y: cardRect.maxY - cardRect.height * 0.18),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.25, y: cardRect.maxY - cardRect.height * 0.18),
            endRadius: cardRect.width * 0.85,
            options: []
        )
    }

    // 3x3 rounded tiles (original LaunchGrid emblem)
    let tilePalette: [(top: (CGFloat, CGFloat, CGFloat), bottom: (CGFloat, CGFloat, CGFloat))] = [
        // Top row
        ((0.99, 0.47, 0.42), (0.86, 0.25, 0.32)), // Coral
        ((0.99, 0.76, 0.31), (0.93, 0.50, 0.17)), // Amber
        ((0.32, 0.88, 0.62), (0.14, 0.66, 0.46)), // Emerald
        // Middle row
        ((0.30, 0.82, 0.98), (0.15, 0.56, 0.89)), // Sky
        ((0.96, 0.98, 1.00), (0.78, 0.85, 0.96)), // Center Frosted Diamond Tile
        ((0.55, 0.53, 0.99), (0.37, 0.31, 0.86)), // Indigo
        // Bottom row
        ((0.95, 0.46, 0.82), (0.75, 0.24, 0.62)), // Magenta
        ((0.36, 0.72, 0.99), (0.21, 0.45, 0.92)), // Cobalt
        ((0.40, 0.90, 0.86), (0.15, 0.66, 0.72))  // Teal
    ]

    let gridPad = cardRect.width * 0.165
    let gap = cardRect.width * 0.068
    let tileSize = (cardRect.width - gridPad * 2 - gap * 2) / 3.0
    let tileRadius = tileSize * 0.28

    for row in 0..<3 {
        for col in 0..<3 {
            let paletteIndex = row * 3 + col
            let colors = tilePalette[paletteIndex]

            // CoreGraphics origin is bottom-left, so row 0 is top row
            let x = cardRect.minX + gridPad + CGFloat(col) * (tileSize + gap)
            let y = cardRect.maxY - gridPad - tileSize - CGFloat(row) * (tileSize + gap)
            let tileRect = CGRect(x: x, y: y, width: tileSize, height: tileSize)
            let tilePath = CGPath(
                roundedRect: tileRect,
                cornerWidth: tileRadius,
                cornerHeight: tileRadius,
                transform: nil
            )

            // Tile drop shadow
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -size * 0.01),
                blur: size * 0.02,
                color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.32)
            )
            ctx.addPath(tilePath)
            ctx.setFillColor(CGColor(red: colors.bottom.0, green: colors.bottom.1, blue: colors.bottom.2, alpha: 1.0))
            ctx.fillPath()
            ctx.restoreGState()

            // Tile gradient fill
            ctx.saveGState()
            ctx.addPath(tilePath)
            ctx.clip()

            let tColors = [
                CGColor(red: colors.top.0, green: colors.top.1, blue: colors.top.2, alpha: 1.0),
                CGColor(red: colors.bottom.0, green: colors.bottom.1, blue: colors.bottom.2, alpha: 1.0)
            ] as CFArray
            if let tGrad = CGGradient(colorsSpace: colorSpace, colors: tColors, locations: [0.0, 1.0]) {
                ctx.drawLinearGradient(
                    tGrad,
                    start: CGPoint(x: tileRect.midX, y: tileRect.maxY),
                    end: CGPoint(x: tileRect.midX, y: tileRect.minY),
                    options: []
                )
            }

            // Inner top highlight
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.32))
            ctx.setLineWidth(max(1.0, size * 0.005))
            ctx.addPath(tilePath)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    // Subtle crisp glass rim on outer card
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1.0, size * 0.006))
    ctx.addPath(cardPath)
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let outputPath: String
if CommandLine.arguments.count >= 2 {
    outputPath = CommandLine.arguments[1]
} else {
    outputPath = "build/AppIcon.icns"
}

let fm = FileManager.default
let outputURL = URL(fileURLWithPath: outputPath)
try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let tempDir = fm.temporaryDirectory.appendingPathComponent("LaunchGridIcon-\(UUID().uuidString)", isDirectory: true)
let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tempDir) }

let specs: [(name: String, pixels: Int)] = [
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
    guard let rep = drawIcon(pixelSize: spec.pixels),
          let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to generate \(spec.name)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetURL.appendingPathComponent(spec.name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputURL.path]
try process.run()
process.waitUntilExit()

if process.terminationStatus != 0 {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}

print("Generated icon: \(outputURL.path)")

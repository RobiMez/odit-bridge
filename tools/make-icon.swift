#!/usr/bin/env swift
import AppKit
import Foundation

// Makes the Mac's icon from the iPhone app's, so both show the same one:
//
//   swift tools/make-icon.swift ../odit-ios/Odit/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
//
// iOS rounds a square icon by itself. A Mac icon brings its own shape: a
// rounded square of 824 on a clear 1024, by Apple's template.

guard CommandLine.arguments.count == 2, let source = NSImage(contentsOfFile: CommandLine.arguments[1]) else {
    fputs("usage: swift tools/make-icon.swift <the 1024 px icon>\n", stderr)
    exit(1)
}
let assets = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    .appendingPathComponent("../OditBridge/Assets.xcassets").standardizedFileURL

func png(_ size: Int, margin: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 32)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    let plate = NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: CGFloat(size) * margin, dy: CGFloat(size) * margin)
    // CALayer's continuous corner is the one macOS draws, so borrow it.
    let layer = CALayer()
    layer.frame = plate
    layer.contents = source
    layer.cornerRadius = plate.width * 0.2237
    layer.cornerCurve = .continuous
    layer.masksToBounds = true
    let canvas = CALayer()
    canvas.frame = NSRect(x: 0, y: 0, width: size, height: size)
    canvas.addSublayer(layer)
    canvas.render(in: NSGraphicsContext.current!.cgContext)
    return rep.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try png(points * scale, margin: 100.0 / 1024).write(to: assets.appendingPathComponent("AppIcon.appiconset/\(name)"))
    }
}
// The logo inside the app's own screens has no margin.
for scale in 1...3 {
    try png(128 * scale, margin: 0).write(to: assets.appendingPathComponent("AppLogo.imageset/logo\(scale == 1 ? "" : "@\(scale)x").png"))
}

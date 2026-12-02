import AppKit

// Draws the app icon: the dark squircle from the app, with Apple's action-blue
// accent gradient on the play mark. Run from build.sh:
//
//   swift Tools/make-icon.swift Assets/AppIcon.png
//
// The 1024 px PNG is committed, so this only runs when the asset is missing.
// Edit the constants below to change the mark.

let output = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Assets/AppIcon.png"

let side = 1024
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: side, pixelsHigh: side,
    bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
) else {
    FileHandle.standardError.write(Data("Could not create bitmap\n".utf8))
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Transparent canvas; the squircle is inset so the drop shadow has room.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)

// Soft shadow, like a native Big Sur icon.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -20),
              blur: 44,
              color: NSColor.black.withAlphaComponent(0.55).cgColor)
let backdrop = NSGradient(colors: [
    NSColor(srgbRed: 0.145, green: 0.161, blue: 0.204, alpha: 1),  // #252933
    NSColor(srgbRed: 0.035, green: 0.039, blue: 0.047, alpha: 1),  // #090A0C
])!
backdrop.draw(in: shape, angle: -90)
ctx.restoreGState()

// Cool glow behind the mark, matching the app's action-blue accent.
ctx.saveGState()
shape.addClip()
let glow = NSGradient(colors: [
    NSColor(srgbRed: 0.10, green: 0.51, blue: 0.95, alpha: 0.30),
    NSColor(srgbRed: 0.10, green: 0.51, blue: 0.95, alpha: 0.0),
])!
glow.draw(in: NSBezierPath(ovalIn: NSRect(x: 202, y: 172, width: 620, height: 620)),
          relativeCenterPosition: .zero)
ctx.restoreGState()

// Hairline rim so the icon keeps an edge on dark wallpapers.
let rim = NSBezierPath(roundedRect: body.insetBy(dx: 3, dy: 3),
                       xRadius: 183, yRadius: 183)
NSColor.white.withAlphaComponent(0.075).setStroke()
rim.lineWidth = 6
rim.stroke()

// Play mark: a rounded triangle, filled with the app's blue accent gradient.
let a = CGPoint(x: 352, y: 296)
let b = CGPoint(x: 352, y: 728)
let c = CGPoint(x: 704, y: 512)

ctx.saveGState()
ctx.beginPath()
ctx.move(to: a)
ctx.addArc(tangent1End: b, tangent2End: c, radius: 46)
ctx.addArc(tangent1End: c, tangent2End: a, radius: 46)
ctx.addArc(tangent1End: a, tangent2End: b, radius: 46)
ctx.closePath()

// Blue halo under the mark so it reads as light rather than a warm glow.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14),
              blur: 34,
              color: NSColor(srgbRed: 0.00, green: 0.40, blue: 0.80, alpha: 0.60).cgColor)
ctx.setFillColor(NSColor(srgbRed: 0.00, green: 0.40, blue: 0.80, alpha: 1).cgColor)
ctx.fillPath()
ctx.restoreGState()

ctx.beginPath()
ctx.move(to: a)
ctx.addArc(tangent1End: b, tangent2End: c, radius: 46)
ctx.addArc(tangent1End: c, tangent2End: a, radius: 46)
ctx.addArc(tangent1End: a, tangent2End: b, radius: 46)
ctx.closePath()
ctx.clip()

let accent = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    colors: [
        NSColor(srgbRed: 0.00, green: 0.40, blue: 0.80, alpha: 1).cgColor,
        NSColor(srgbRed: 0.10, green: 0.51, blue: 0.95, alpha: 1).cgColor,
    ] as CFArray,
    locations: [0, 1]
)!
ctx.drawLinearGradient(accent,
                       start: CGPoint(x: 352, y: 728),
                       end: CGPoint(x: 704, y: 512),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("Could not encode PNG\n".utf8))
    exit(1)
}

let url = URL(fileURLWithPath: output)
try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                        withIntermediateDirectories: true)
try png.write(to: url)
print("Wrote \(output) (\(png.count) bytes)")

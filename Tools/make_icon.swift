// Draws Keepfront's app icon: swift Tools/make_icon.swift Source/icon.png
// A deep indigo tile, a dim window pushed to the back and a coral window held firmly in front,
// with a small shield-like tab on its title bar.

import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let size: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
ctx.translateBy(x: 0, y: size); ctx.scaleBy(x: 1, y: -1) // top-left origin

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func rounded(_ r: CGRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) }

let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: rgb(0x000000, 0.3).cgColor)
rgb(0x1B1F3B).setFill(); rounded(tile, 185).fill()
ctx.restoreGState()
ctx.saveGState()
rounded(tile, 185).addClip()
NSGradient(colors: [rgb(0x2B2F5E), rgb(0x141730)])!.draw(in: tile, angle: -90)
// soft glow behind the front window
NSGradient(colors: [rgb(0xFF7A59, 0.35), rgb(0xFF7A59, 0)])!.draw(fromCenter: CGPoint(x: 470, y: 580), radius: 0, toCenter: CGPoint(x: 470, y: 580), radius: 420, options: [])

// Back window (the one that tried to jump in), dim and slightly askew
ctx.saveGState()
ctx.translateBy(x: 640, y: 380); ctx.rotate(by: 0.10); ctx.translateBy(x: -640, y: -380)
let back = CGRect(x: 420, y: 230, width: 400, height: 300)
rgb(0x5A5F93, 0.55).setFill(); rounded(back, 44).fill()
rgb(0x8C91C7, 0.5).setFill(); rounded(CGRect(x: 420, y: 230, width: 400, height: 64), 44).fill()
NSBezierPath(rect: CGRect(x: 420, y: 262, width: 400, height: 32)).fill()
ctx.restoreGState()

// Front window
let front = CGRect(x: 205, y: 360, width: 560, height: 420)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -22), blur: 46, color: rgb(0x000000, 0.45).cgColor)
rgb(0xFFF6F1).setFill(); rounded(front, 56).fill()
ctx.restoreGState()
ctx.saveGState()
rounded(front, 56).addClip()
NSGradient(colors: [rgb(0xFF8A66), rgb(0xF2603F)])!.draw(in: CGRect(x: 205, y: 360, width: 560, height: 96), angle: -90)
ctx.restoreGState()
for (i, c) in [0xFFFFFF, 0xFFFFFF, 0xFFFFFF].enumerated() {
    rgb(UInt32(c), 0.85).setFill()
    NSBezierPath(ovalIn: CGRect(x: 245 + Double(i) * 46, y: 392, width: 30, height: 30)).fill()
}
// text cursor and typed line: you keep typing in the front window
rgb(0x1B1F3B).setFill()
rounded(CGRect(x: 260, y: 520, width: 300, height: 30), 15).fill()
rgb(0x1B1F3B, 0.35).setFill()
rounded(CGRect(x: 260, y: 590, width: 400, height: 26), 13).fill()
rounded(CGRect(x: 260, y: 650, width: 220, height: 26), 13).fill()
rgb(0xF2603F).setFill()
rounded(CGRect(x: 580, y: 508, width: 16, height: 56), 8).fill()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")

// Renders the ZFight app icon (1024 px) and writes an .iconset for iconutil.
// Usage: swift scripts/make_icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ size: Int) -> Data {
    let s = CGFloat(size)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s / 1024, y: s / 1024)

    // macOS icon grid: 824 pt body, centred, with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(path); ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let bg = CGGradient(colorsSpace: cs, colors: [CGColor(srgbRed: 0.10, green: 0.11, blue: 0.16, alpha: 1),
                                                  CGColor(srgbRed: 0.03, green: 0.03, blue: 0.05, alpha: 1)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // Two planes in perspective that cut through each other.
    func plane(_ pts: [CGPoint]) -> CGPath {
        let p = CGMutablePath(); p.addLines(between: pts); p.closeSubpath(); return p
    }
    let a = plane([CGPoint(x: 220, y: 330), CGPoint(x: 700, y: 250), CGPoint(x: 810, y: 560), CGPoint(x: 330, y: 640)])
    let b = plane([CGPoint(x: 240, y: 470), CGPoint(x: 720, y: 400), CGPoint(x: 790, y: 760), CGPoint(x: 310, y: 820)])
    let blue = [CGColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1), CGColor(srgbRed: 0.45, green: 0.35, blue: 1, alpha: 1)]
    let warm = [CGColor(srgbRed: 1, green: 0.62, blue: 0.04, alpha: 1), CGColor(srgbRed: 1, green: 0.30, blue: 0.55, alpha: 1)]
    func fill(_ p: CGPath, _ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
        ctx.saveGState(); ctx.addPath(p); ctx.clip()
        ctx.drawLinearGradient(CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: [0, 1])!, start: from, end: to, options: [])
        ctx.restoreGState()
    }
    fill(a, blue, CGPoint(x: 220, y: 330), CGPoint(x: 810, y: 560))
    fill(b, warm, CGPoint(x: 240, y: 470), CGPoint(x: 790, y: 760))

    // Where they overlap, the surfaces "z-fight": interleaved stripes of both.
    ctx.saveGState()
    ctx.addPath(a); ctx.clip()
    ctx.addPath(b); ctx.clip()
    for i in stride(from: -400, through: 1400, by: 44) {
        let x = CGFloat(i)
        let stripe = plane([CGPoint(x: x, y: 0), CGPoint(x: x + 22, y: 0), CGPoint(x: x + 22 - 300, y: 1024), CGPoint(x: x - 300, y: 1024)])
        fill(stripe, blue, CGPoint(x: 220, y: 330), CGPoint(x: 810, y: 560))
    }
    ctx.restoreGState()

    // Thin highlight on the plane edges.
    ctx.setLineWidth(4)
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
    ctx.addPath(a); ctx.strokePath()
    ctx.addPath(b); ctx.strokePath()
    ctx.restoreGState()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: out.appendingPathComponent("icon_\(name).png"))
}

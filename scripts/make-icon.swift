// Draws the app icon. Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let S: CGFloat = 1024
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func c(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255,
                                          CGFloat(hex & 255) / 255, a])!
}
func gradient(_ stops: [(CGColor, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: stops.map(\.0) as CFArray, locations: stops.map(\.1))!
}
func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func draw(_ g: CGContext) {
    // Tile
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = rounded(tile, 186)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: c(0x000000, 0.35))
    g.addPath(tilePath); g.setFillColor(c(0x2B2A8C)); g.fillPath()
    g.restoreGState()

    g.saveGState()
    g.addPath(tilePath); g.clip()
    g.drawLinearGradient(gradient([(c(0x6D5BFF), 0), (c(0x3A34C9), 0.5), (c(0x17164F), 1)]),
                         start: CGPoint(x: 260, y: 924), end: CGPoint(x: 760, y: 100),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Light coming out of the folder
    let glow = CGPoint(x: 512, y: 610)
    g.drawRadialGradient(gradient([(c(0x5FF0E0, 0.75), 0), (c(0x4CC9F0, 0.25), 0.5), (c(0x4CC9F0, 0), 1)]),
                         startCenter: glow, startRadius: 0, endCenter: glow, endRadius: 400, options: [])
    g.restoreGState()

    // Folder back, with a tab on the left
    let back = CGMutablePath()
    let corners: [(CGFloat, CGFloat, CGFloat)] = [
        (232, 270, 40), (232, 676, 48), (436, 676, 36), (492, 612, 36), (792, 612, 48), (792, 270, 40),
    ]
    back.move(to: CGPoint(x: 232, y: 450))
    for i in 1...corners.count {
        let (x, y, r) = corners[i % corners.count], next = corners[(i + 1) % corners.count]
        back.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: next.0, y: next.1), radius: r)
    }
    back.closeSubpath()
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -6), blur: 30, color: c(0x0B0A33, 0.4))
    g.addPath(back); g.setFillColor(c(0x1768C4)); g.fillPath()
    g.restoreGState()
    g.saveGState()
    g.addPath(back); g.clip()
    g.drawLinearGradient(gradient([(c(0x2E9FE6), 0), (c(0x1450A8), 1)]),
                         start: CGPoint(x: 512, y: 676), end: CGPoint(x: 512, y: 400), options: [])
    g.restoreGState()

    // Target rising from the folder
    let o = CGPoint(x: 512, y: 600)
    g.saveGState()
    g.setShadow(offset: .zero, blur: 40, color: c(0x5FF0E0, 0.9))
    g.setStrokeColor(c(0xFFFFFF)); g.setLineCap(.round); g.setLineWidth(32)
    g.strokeEllipse(in: CGRect(x: o.x - 156, y: o.y - 156, width: 312, height: 312))
    for (dx, dy) in [(0.0, 1.0), (1.0, 0.0), (-1.0, 0.0)] as [(CGFloat, CGFloat)] {
        g.move(to: CGPoint(x: o.x + dx * 104, y: o.y + dy * 104))
        g.addLine(to: CGPoint(x: o.x + dx * 214, y: o.y + dy * 214))
    }
    g.strokePath()
    g.setFillColor(c(0xFFD166))
    g.fillEllipse(in: CGRect(x: o.x - 36, y: o.y - 36, width: 72, height: 72))
    g.restoreGState()

    // Folder front
    let front = rounded(CGRect(x: 212, y: 240, width: 600, height: 290), 56)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: c(0x0B0A33, 0.55))
    g.addPath(front); g.setFillColor(c(0x3FC5F0)); g.fillPath()
    g.restoreGState()
    g.saveGState()
    g.addPath(front); g.clip()
    g.drawLinearGradient(gradient([(c(0x8BF3EA), 0), (c(0x45C8F2), 0.45), (c(0x2A8FE6), 1)]),
                         start: CGPoint(x: 512, y: 530), end: CGPoint(x: 512, y: 240), options: [])
    g.addPath(front); g.setStrokeColor(c(0xFFFFFF, 0.55)); g.setLineWidth(6); g.strokePath()
    g.restoreGState()
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = pt * scale
        let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.interpolationQuality = .high
        g.scaleBy(x: CGFloat(px) / S, y: CGFloat(px) / S)
        draw(g)
        let png = NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: out.appendingPathComponent("icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
    }
}

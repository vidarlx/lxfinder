import AppKit
/// Draws the app icon at every size macOS wants. Run Icon/make.sh after changing the drawing.
@main struct MakeIcon { static func main() {
    let out = CommandLine.arguments[1]
    for pt in [16, 32, 128, 256, 512] { for scale in [1, 2] {
        let px = pt * scale, s = CGFloat(px)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let m = s * 0.098, box = NSRect(x: m, y: m, width: s - 2 * m, height: s - 2 * m)
        let plate = NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225)
        NSGradient(starting: NSColor(srgbRed: 0.36, green: 0.66, blue: 1, alpha: 1), ending: NSColor(srgbRed: 0.04, green: 0.31, blue: 0.82, alpha: 1))!.draw(in: plate, angle: -90)
        let shadow = NSShadow(); shadow.shadowColor = .black.withAlphaComponent(0.35); shadow.shadowBlurRadius = s * 0.025; shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
        shadow.set()
        let f = s * 0.66
        NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        Skin.openFolder.draw(in: NSRect(x: (s - f) / 2 - f * 0.02, y: (s - f) / 2, width: f, height: f))
        NSGraphicsContext.current?.cgContext.endTransparencyLayer()
        NSGraphicsContext.current?.flushGraphics()
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
    } }
} }

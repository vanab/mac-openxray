import AppKit

// Render at each target size to keep the diagonal cuts clean in Finder and the Dock.
func drawIcon(_ side: Int) throws -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                               bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func color(_ c: Int, _ alpha: CGFloat = 1) -> CGColor {
        let rgb = [c >> 16, c >> 8 & 255, c & 255].map { CGFloat($0) / 255 }
        return CGColor(colorSpace: space, components: rgb + [alpha])!
    }
    func path(_ points: [(CGFloat, CGFloat)]) -> CGPath {
        let shape = CGMutablePath()
        shape.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        shape.closeSubpath()
        return shape
    }
    func polygon(_ points: [(CGFloat, CGFloat)], _ fill: CGColor) {
        context.addPath(path(points))
        context.setFillColor(fill)
        context.fillPath()
    }
    func sky(_ colors: [Int], _ locations: [CGFloat], _ minY: CGFloat, _ maxY: CGFloat) {
        let gradient = CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray,
                                  locations: locations)!
        context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: minY), end: CGPoint(x: 512, y: maxY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    let scale = CGFloat(side) / 1024
    context.scaleBy(x: scale, y: scale)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 184, cornerHeight: 184, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -13 * scale), blur: 24 * scale, color: color(0x000000, 0.32))
    context.addPath(tile)
    context.setFillColor(color(0x17202A))
    context.fillPath()
    context.restoreGState()
    context.addPath(tile)
    context.clip()
    sky([0x131B24, 0xE07E3C, 0x9C5538, 0x354450, 0x121D27], [0, 0.26, 0.41, 0.74, 1], 100, 925)
    let sunset = CGGradient(colorsSpace: space,
                            colors: [color(0xFFDA85, 0.95), color(0xFC8035, 0.1), color(0xFC8035, 0)] as CFArray,
                            locations: [0, 0.59, 1])!
    context.drawRadialGradient(sunset, startCenter: CGPoint(x: 708, y: 292), startRadius: 14,
                               endCenter: CGPoint(x: 708, y: 292), endRadius: 455, options: [])
    polygon([(70, 370), (210, 334), (306, 347), (422, 299), (592, 306), (738, 274),
             (890, 312), (950, 301), (950, 60), (70, 60)], color(0x2E2F35, 0.64))
    polygon([(63, 336), (230, 293), (511, 249), (638, 270), (750, 242), (939, 268),
             (950, 56), (63, 56)], color(0x141F28))
    if side >= 64 {
        let steel = color(0x141F28)
        for (x, y, w, h) in [(125, 297, 106, 73), (197, 348, 11, 133), (225, 300, 49, 30),
                              (797, 226, 59, 73), (865, 218, 4, 153), (810, 349, 108, 7)] {
            context.setFillColor(steel)
            context.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        context.setLineWidth(3)
        context.setStrokeColor(steel)
        context.addLines(between: [CGPoint(x: 811, y: 355), CGPoint(x: 867, y: 380), CGPoint(x: 912, y: 355)])
        context.strokePath()
    }
    let mark = path([(228, 767), (405, 767), (512, 613), (621, 767), (798, 767),
                     (604, 522), (797, 274), (616, 274), (512, 425), (407, 274),
                     (227, 274), (421, 522)])
    context.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 16 * scale, color: color(0x060B0D, 0.5))
    context.addPath(mark)
    context.setFillColor(color(0xFFF9ED))
    context.fillPath()
    context.setShadow(offset: .zero, blur: 0, color: nil)
    context.setStrokeColor(color(0xFFFFFF, 0.21))
    context.addPath(tile)
    context.setLineWidth(6)
    context.strokePath()
    return rep.representation(using: .png, properties: [:])!
}

let directory = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for factor in 1...2 {
        let suffix = factor == 1 ? "" : "@2x"
        let file = directory.appending(path: "icon_\(size)x\(size)\(suffix).png")
        try drawIcon(size * factor).write(to: file)
    }
}

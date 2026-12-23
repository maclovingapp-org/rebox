// Draws the layers of App/Resources/AppIcon.icon: mail in an orange glass folder.
//   swift design/draw-icon.swift App/Resources/AppIcon.icon/Assets
import AppKit
import CoreImage

let folder = CommandLine.arguments[1]
let size = 1024.0
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
    CGColor(colorSpace: space, components: [Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255, alpha])!
}

/// Coordinates run from the top left.
func image(_ draw: (CGContext) -> Void) -> CGImage {
    let context = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: size)
    context.scaleBy(x: 1, y: -1)
    draw(context)
    return context.makeImage()!
}

func layer(_ name: String, _ draw: (CGContext) -> Void) {
    let png = NSBitmapImageRep(cgImage: image(draw)).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
}

let full = CGRect(x: 0, y: 0, width: size, height: size)

func blurred(_ source: CGImage, _ radius: Double) -> CGImage {
    let input = CIImage(cgImage: source)
    return CIContext().createCGImage(input.applyingGaussianBlur(sigma: radius), from: input.extent, format: .RGBA8, colorSpace: space)!
}

extension CGContext {
    func scoped(_ body: () -> Void) { saveGState(); body(); restoreGState() }

    func gradient(_ stops: [(Double, CGColor)], from: CGPoint, to: CGPoint) {
        let gradient = CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map { CGFloat($0.0) })!
        drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func glow(_ inner: CGColor, _ outer: CGColor, at center: CGPoint, radius: Double) {
        let gradient = CGGradient(colorsSpace: space, colors: [inner, outer] as CFArray, locations: [0, 1])!
        drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    /// A soft shadow. Shadow offsets ignore the flipped coordinates, so up is positive.
    func shadow(of path: CGPath, up: Double, blur: Double, _ shade: CGColor) {
        scoped {
            setShadow(offset: CGSize(width: 0, height: up), blur: blur, color: shade)
            addPath(path); setFillColor(color(0xB93A00)); fillPath()
        }
    }

    /// Images are stored bottom up, so turn them back over.
    func place(_ image: CGImage) {
        scoped { translateBy(x: 0, y: size); scaleBy(x: 1, y: -1); draw(image, in: full) }
    }

    func clipped(to path: CGPath, _ body: () -> Void) { scoped { addPath(path); clip(); body() } }
}

func rounded(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// Fine scratches in the glass, the same ones on every run.
func drawScratches(_ context: CGContext, count: Int, seed: UInt64, in area: CGRect, strength: Double) {
    var state = seed
    func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 33) / Double(1 << 31)
    }
    for _ in 0..<count {
        let start = CGPoint(x: area.minX + next() * area.width, y: area.minY + next() * area.height)
        let angle = next() * 2 * .pi, length = 16 + pow(next(), 4) * 380, bend = (next() - 0.5) * length * 0.06
        let end = CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        let middle = CGPoint(x: (start.x + end.x) / 2 - sin(angle) * bend, y: (start.y + end.y) / 2 + cos(angle) * bend)
        context.move(to: start); context.addQuadCurve(to: end, control: middle)
        context.setLineWidth(0.8 + next()); context.setLineCap(.round)
        context.setStrokeColor(color(0xFFE6D2, strength * (0.3 + next() * 0.7))); context.strokePath()
    }
}

// MARK: The sheets

func drawSheet(_ context: CGContext) {
    let sheet = rounded(199, 194, 626, 800, 80)
    context.shadow(of: sheet, up: -6, blur: 50, color(0x8A2A00, 0.35))
    context.addPath(sheet); context.setFillColor(color(0xFFFFFF)); context.fillPath()
    for (top, fade) in [(290.0, 1.0), (474.0, 1.0)] {
        context.addPath(rounded(264, top, 400, 48, 24)); context.setFillColor(color(0xE6E0DC, fade)); context.fillPath()
        context.clipped(to: rounded(264, top + 64, 242, 48, 24)) {
            context.gradient([(0, color(0xE9E4E0)), (1, color(0xF5F2F0))], from: CGPoint(x: 264, y: 0), to: CGPoint(x: 506, y: 0))
        }
        context.addPath(rounded(690, top + 20, 72, 72, 22)); context.setStrokeColor(color(0xE6E0DC)); context.setLineWidth(8); context.strokePath()
    }
}

layer("wall") { context in
    context.gradient([(0, color(0xF75A0C)), (1, color(0xEA4A00))], from: .zero, to: CGPoint(x: 0, y: size))
    drawScratches(context, count: 45, seed: 11, in: full, strength: 0.13)
}

layer("sheets") { context in
    for (angle, shade) in [(4.5, 0.30), (-4.5, 0.30)] {
        context.scoped {
            context.translateBy(x: 512, y: 500); context.rotate(by: angle * .pi / 180); context.translateBy(x: -512, y: -500)
            let back = rounded(252, 143, 520, 700, 76)
            context.addPath(back); context.setFillColor(color(0xFFFFFF, shade)); context.fillPath()
            context.addPath(rounded(253.5, 144.5, 517, 697, 75)); context.setStrokeColor(color(0xFFFFFF, 0.16)); context.setLineWidth(3); context.strokePath()
        }
    }
    drawSheet(context)
}

// MARK: The folder

let front = CGMutablePath()
front.move(to: CGPoint(x: -40, y: 1064))
front.addLine(to: CGPoint(x: -40, y: 560))
front.addLine(to: CGPoint(x: 0, y: 530))
front.addCurve(to: CGPoint(x: 142, y: 386), control1: CGPoint(x: 8, y: 440), control2: CGPoint(x: 60, y: 386))
front.addLine(to: CGPoint(x: 350, y: 386))
front.addCurve(to: CGPoint(x: 478, y: 464), control1: CGPoint(x: 412, y: 386), control2: CGPoint(x: 446, y: 416))
front.addCurve(to: CGPoint(x: 606, y: 536), control1: CGPoint(x: 510, y: 512), control2: CGPoint(x: 546, y: 536))
front.addLine(to: CGPoint(x: 886, y: 536))
front.addCurve(to: CGPoint(x: 1024, y: 676), control1: CGPoint(x: 966, y: 536), control2: CGPoint(x: 1018, y: 594))
front.addLine(to: CGPoint(x: 1064, y: 700))
front.addLine(to: CGPoint(x: 1064, y: 1064))
front.closeSubpath()

layer("folder") { context in
    context.shadow(of: front, up: 8, blur: 46, color(0xB03A00, 0.30))
    context.clipped(to: front) {
        context.gradient([(0, color(0xFF8A3D)), (0.45, color(0xFF741F)), (1, color(0xEC5A0A))], from: CGPoint(x: 0, y: 386), to: CGPoint(x: 0, y: size))
        // The sheet seen through the glass: blurred, and fading away lower down.
        let sheet = blurred(image { $0.addPath(rounded(199, 194, 626, 800, 80)); $0.setFillColor(color(0xFFF1E4)); $0.fillPath() }, 10)
        let seen = image { inner in
            inner.place(sheet)
            inner.setBlendMode(.destinationIn)
            inner.gradient([(0, color(0xFFFFFF, 0.74)), (0.45, color(0xFFFFFF, 0.42)), (1, color(0xFFFFFF, 0))], from: CGPoint(x: 0, y: 386), to: CGPoint(x: 0, y: 660))
        }
        context.place(seen)
        drawScratches(context, count: 90, seed: 29, in: CGRect(x: 0, y: 380, width: size, height: 644), strength: 0.17)
        // Light along the top edge of the glass.
        context.addPath(front); context.setLineWidth(8); context.replacePathWithStrokedPath(); context.clip()
        context.gradient([(0, color(0xFFE3CC, 0.85)), (0.5, color(0xFFC59A, 0.7)), (1, color(0xFFC59A, 0))], from: CGPoint(x: 0, y: 386), to: CGPoint(x: 0, y: 760))
    }
    // An envelope pressed into the corner.
    let mark = rounded(126, 764, 168, 124, 30)
    context.scoped {
        context.setShadow(offset: CGSize(width: 0, height: -4), blur: 3, color: color(0xFFB583, 0.55))
        context.addPath(mark); context.setFillColor(color(0xC94400)); context.fillPath()
    }
    context.clipped(to: mark) {
        context.gradient([(0, color(0xCB4500)), (1, color(0xD85007))], from: CGPoint(x: 0, y: 764), to: CGPoint(x: 0, y: 888))
        context.addLines(between: [CGPoint(x: 150, y: 796), CGPoint(x: 210, y: 838), CGPoint(x: 270, y: 796)])
        context.setLineWidth(15); context.setLineCap(.round); context.setLineJoin(.round)
        context.setStrokeColor(color(0xF97A30)); context.strokePath()
    }
}

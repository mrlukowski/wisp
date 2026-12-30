// Wisp — original vector artwork, rendered separately for each icon size.
import AppKit

typealias Point = CGPoint
typealias Path = CGPath

func rgb(_ value: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    func component(_ shift: Int) -> CGFloat { CGFloat((value >> shift) & 255) / 255 }
    return NSColor(srgbRed: component(16), green: component(8), blue: component(0), alpha: alpha).cgColor
}

func disk(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
}

func tile(_ inset: CGFloat) -> Path {
    let edge = 100 + inset, a = 300 + inset, control = 164 + inset
    let p = CGMutablePath()
    p.move(to: Point(x: edge, y: a))
    p.addCurve(to: Point(x: a, y: edge), control1: Point(x: edge, y: control), control2: Point(x: control, y: edge))
    p.addLine(to: Point(x: 1024-a, y: edge))
    p.addCurve(to: Point(x: 1024-edge, y: a), control1: Point(x: 1024-control, y: edge), control2: Point(x: 1024-edge, y: control))
    p.addLine(to: Point(x: 1024-edge, y: 1024-a))
    p.addCurve(to: Point(x: 1024-a, y: 1024-edge), control1: Point(x: 1024-edge, y: 1024-control), control2: Point(x: 1024-control, y: 1024-edge))
    p.addLine(to: Point(x: a, y: 1024-edge))
    p.addCurve(to: Point(x: edge, y: 1024-a), control1: Point(x: control, y: 1024-edge), control2: Point(x: edge, y: 1024-control))
    p.closeSubpath()
    return p
}

func render(size: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(size)/1024
    let small = size < 64
    ctx.scaleBy(x: k, y: -k)
    ctx.translateBy(x: 0, y: -1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    defer { NSGraphicsContext.restoreGraphicsState() }

    func draw(_ path: Path, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.addPath(path)
        ctx.fillPath()
    }
    func stroke(_ path: Path, _ width: CGFloat, _ color: CGColor) {
        ctx.setLineWidth(width)
        ctx.setStrokeColor(color)
        ctx.addPath(path)
        ctx.strokePath()
    }
    func gradient(_ path: Path, _ colors: [CGColor], _ from: Point, _ to: Point) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let ramp = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        ctx.drawLinearGradient(ramp, start: from, end: to, options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
        ctx.restoreGState()
    }
    func shadow(_ path: Path, _ dy: CGFloat, _ blur: CGFloat, _ alpha: CGFloat) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -dy*k), blur: blur*k, color: rgb(0x000D21, alpha))
        draw(path, rgb(0x031B31))
        ctx.restoreGState()
    }
    func vertical(_ path: Path, _ colors: [UInt32], _ top: CGFloat, _ bottom: CGFloat) {
        gradient(path, colors.map { rgb($0) }, Point(x: 0,y: top), Point(x: 0,y: bottom))
    }

    // The soft upper-left highlight and narrow rim give the square a shallow bevel.
    shadow(tile(0), 15, 23, 0.32)
    gradient(tile(0), [rgb(0x12626B), rgb(0x103953), rgb(0x0C1731)], Point(x: 230, y: 98), Point(x: 652,y: 898))
    gradient(tile(3), [rgb(0x6CE8D3,0.25),rgb(0x6CE8D3,0)], Point(x: 130,y: 100), Point(x: 450,y: 530))
    if !small {
        stroke(tile(3), 5, rgb(0xCAFFFC,0.19))
        stroke(tile(11), 9, rgb(0x06102A,0.085))
    }

    let wave = CGMutablePath()
    wave.move(to: Point(x: 233, y: 528))
    wave.addCurve(to: Point(x: 450, y: 325), control1: Point(x: 365, y: 528), control2: Point(x: 382, y: 325))
    wave.addCurve(to: Point(x: 587, y: 692), control1: Point(x: 537, y: 325), control2: Point(x: 490, y: 692))
    wave.addCurve(to: Point(x: 791, y: 489), control1: Point(x: 662, y: 692), control2: Point(x: 655, y: 489))
    let width: CGFloat = small ? 87 : 75
    if !small {
        let trailing = CGMutablePath()
        trailing.move(to: Point(x: 233, y: 528))
        trailing.addCurve(to: Point(x: 430, y: 451), control1: Point(x: 342, y: 528), control2: Point(x: 361, y: 451))
        trailing.addCurve(to: Point(x: 599, y: 567), control1: Point(x: 527, y: 451), control2: Point(x: 525, y: 567))
        trailing.addCurve(to: Point(x: 791, y: 489), control1: Point(x: 675, y: 567), control2: Point(x: 710, y: 489))
        let echo = trailing.copy(strokingWithWidth: 61, lineCap: .round, lineJoin: .round, miterLimit: 1)
        gradient(echo, [rgb(0x44CECC),rgb(0x347DAB),rgb(0x34B0C7)], Point(x: 330,y: 420), Point(x: 720,y: 570))
    }
    let body = wave.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
    shadow(body, 11, 23, 0.44)
    gradient(body,[rgb(0xC5FFF7),rgb(0x78FBE0),rgb(0x25E7CC)],Point(x: 422,y: 305),Point(x: 567,y: 695))
    let spark = disk(738,315,small ? 67 : 59)
    shadow(spark, 9, 17, 0.24)
    vertical(spark, [0xFF9473, 0xFF544E, 0xF94046], 260,365)
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1,2] {
        let suffix = scale == 1 ? "" : "@2x"
        let url = URL(fileURLWithPath: "Wisp.iconset/icon_\(points)x\(points)\(suffix).png")
        try render(size: points*scale).write(to: url)
    }
}

// Renders the app icon: the app's sky, with a plane at the end of its route.
// Usage: swift make-icon.swift <AppIcon.appiconset directory> [--watch]
// With --watch, only the day icon, with the drawing pulled in from the edge of the watch's circle.
import AppKit
import CoreImage

let side: CGFloat = 1024
guard CommandLine.arguments.count > 1 else { fatalError("Pass the .appiconset directory.") }
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let forWatch = CommandLine.arguments.contains("--watch")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func canvas(opaque: Bool) -> CGContext {
    let info = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
    let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info.rawValue)!
    // Drawn from the top left, as the app is.
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)
    return context
}

/// A soft cloud: ovals run together and blurred.
func cloud(_ context: CGContext, at center: CGPoint, width: CGFloat, strength: CGFloat) {
    let layer = canvas(opaque: false)
    let k = width / 300
    layer.setFillColor(color(0xFFFFFF))
    for oval in [CGRect(x: -150, y: -10, width: 300, height: 76), CGRect(x: -100, y: -48, width: 138, height: 92), CGRect(x: 10, y: -32, width: 102, height: 70)] {
        layer.fillEllipse(in: CGRect(x: center.x + oval.minX * k, y: center.y + oval.minY * k, width: oval.width * k, height: oval.height * k))
    }
    let input = CIImage(cgImage: layer.makeImage()!)
    let soft = input.clampedToExtent().applyingGaussianBlur(sigma: Double(11 * k)).cropped(to: input.extent)
    let image = CIContext().createCGImage(soft, from: input.extent)!
    context.saveGState()
    context.setAlpha(strength)
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    context.restoreGState()
}

/// An airliner seen from above, pointing up, about 2 units tall and centred on the origin.
func plane() -> CGPath {
    let half: [(CGPoint, CGPoint?)] = [
        (CGPoint(x: 0.105, y: -0.72), CGPoint(x: 0.1, y: -0.95)),
        (CGPoint(x: 0.115, y: -0.3), nil),
        (CGPoint(x: 0.93, y: 0.3), nil),
        (CGPoint(x: 0.97, y: 0.46), CGPoint(x: 0.98, y: 0.35)),
        (CGPoint(x: 0.115, y: 0.22), nil),
        (CGPoint(x: 0.085, y: 0.66), nil),
        (CGPoint(x: 0.36, y: 0.88), nil),
        (CGPoint(x: 0.37, y: 0.99), CGPoint(x: 0.39, y: 0.91)),
        (CGPoint(x: 0, y: 0.89), nil),
    ]
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 0, y: -1))
    for (point, control) in half {
        if let control { path.addQuadCurve(to: point, control: control) } else { path.addLine(to: point) }
    }
    // The other wing, back up to the nose.
    func mirror(_ point: CGPoint) -> CGPoint { CGPoint(x: -point.x, y: point.y) }
    let points = [CGPoint(x: 0, y: -1)] + half.map(\.0)
    for index in stride(from: half.count - 1, through: 0, by: -1) {
        let target = mirror(points[index])
        if let control = half[index].1 { path.addQuadCurve(to: target, control: mirror(control)) } else { path.addLine(to: target) }
    }
    path.closeSubpath()
    return path
}

/// The route: from low on the left, curving up to the plane.
let start = CGPoint(x: 196, y: 806)
let bend = CGPoint(x: 300, y: 500)
let end = CGPoint(x: 610, y: 420)

let planeSize: CGFloat = 268

/// A point on the route; the line stops inside the plane's tail, which points along it.
func route(at t: CGFloat) -> CGPoint {
    let u = 1 - t
    return CGPoint(x: u * u * start.x + 2 * u * t * bend.x + t * t * end.x, y: u * u * start.y + 2 * u * t * bend.y + t * t * end.y)
}
let tailAt = stride(from: CGFloat(1), through: 0, by: -0.002).first { hypot(route(at: $0).x - end.x, route(at: $0).y - end.y) > planeSize * 0.82 } ?? 1
let tail = route(at: tailAt)

func drawRoute(_ context: CGContext, line: CGColor, body: CGColor) {
    context.setLineCap(.round)
    context.setStrokeColor(line)
    context.setFillColor(line)
    context.setLineWidth(22)
    context.move(to: start)
    for step in 1...80 { context.addLine(to: route(at: tailAt * CGFloat(step) / 80)) }
    context.strokePath()
    context.fillEllipse(in: CGRect(x: start.x - 40, y: start.y - 40, width: 80, height: 80))

    context.saveGState()
    context.translateBy(x: end.x, y: end.y)
    context.rotate(by: atan2(end.y - tail.y, end.x - tail.x) + .pi / 2)
    context.scaleBy(x: planeSize, y: planeSize)
    context.addPath(plane())
    context.setFillColor(body)
    context.setStrokeColor(body)
    context.setLineJoin(.round)
    context.setLineWidth(0.035)
    context.drawPath(using: .fillStroke)
    context.restoreGState()
}

func fillSky(_ context: CGContext, _ colors: [UInt32]) {
    let stops = colors.indices.map { CGFloat($0) / CGFloat(colors.count - 1) }
    let gradient = CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray, locations: stops)!
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: side), options: [])
}

func glow(_ context: CGContext, _ hex: UInt32, _ strength: CGFloat) {
    let gradient = CGGradient(colorsSpace: space, colors: [color(hex, strength), color(hex, 0)] as CFArray, locations: [0, 1])!
    let center = CGPoint(x: 880, y: 120)
    context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: 560, options: [])
}

func write(_ context: CGContext, _ name: String) throws {
    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: folder.appendingPathComponent(name))
}

let day = canvas(opaque: true)
fillSky(day, [0x4A97F2, 0x84BEFF, 0xC6E1FF, 0xFFE3D0, 0xFFC7A2])
glow(day, 0xFFF3CF, 0.85)
cloud(day, at: CGPoint(x: 200, y: 290), width: 520, strength: 0.75)
cloud(day, at: CGPoint(x: 780, y: 800), width: 760, strength: 0.9)
if forWatch {
    day.translateBy(x: side / 2, y: side / 2)
    day.scaleBy(x: 0.86, y: 0.86)
    day.translateBy(x: -side / 2, y: -side / 2)
}
drawRoute(day, line: color(0xB97A06), body: color(0x0A1F44))
try write(day, "icon-1024.png")
if forWatch { exit(0) }

let night = canvas(opaque: true)
fillSky(night, [0x040819, 0x0A1540, 0x142767, 0x23409A, 0x3B58BE])
glow(night, 0xA9C3FF, 0.2)
var seed: UInt64 = 7919
for _ in 0..<34 {
    func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 33) % 10_000) / 10_000 }
    let size = 4 + next() * 7
    night.setFillColor(color(0xFFFFFF, 0.3 + next() * 0.6))
    night.fillEllipse(in: CGRect(x: next() * side, y: next() * side * 0.62, width: size, height: size))
}
cloud(night, at: CGPoint(x: 780, y: 800), width: 760, strength: 0.16)
drawRoute(night, line: color(0xFFD166), body: color(0xEEF3FF))
try write(night, "icon-dark-1024.png")

// The system colours this one itself, from its greys.
let tinted = canvas(opaque: true)
fillSky(tinted, [0x101010, 0x262626])
drawRoute(tinted, line: color(0x9A9A9A), body: color(0xFFFFFF))
try write(tinted, "icon-tinted-1024.png")
print("Wrote three icons to \(folder.path)")

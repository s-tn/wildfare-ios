import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

// MARK: - Sky

/// The page behind everything: a daytime sky with slow clouds, or a night sky when the phone is
/// in dark mode, with the weather at the home airport in it.
struct SkyBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SkyCanvas(look: SkyLook.current(dark: scheme == .dark, still: reduceMotion))
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Sky laid over the very top of a page, fading out below the clock, so text slides away under
/// it instead of behind a grey bar.
struct SkyTopFade: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let top = Color(UIColor(hex: SkyLook.current(dark: scheme == .dark, still: true).colors.early[0]))
        GeometryReader { proxy in
            LinearGradient(
                stops: [.init(color: top, location: 0), .init(color: top, location: 0.72), .init(color: top.opacity(0), location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: proxy.safeAreaInsets.top + 22)
            .ignoresSafeArea(edges: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Everything that decides how the sky is drawn.
struct SkyLook: Equatable {
    var dark: Bool
    var condition: SkyCondition
    /// Wind moves the clouds along: 1 on a calm day, up to about twice that in a gale.
    var pace: Double
    var still: Bool

    @MainActor
    static func current(dark: Bool, still: Bool) -> SkyLook {
        let reading = SkyWeather.shared.reading
        return SkyLook(
            dark: dark,
            condition: reading?.condition ?? .partly,
            pace: 1 + min(max((reading?.windKph ?? 0) / 50, 0), 1),
            still: still
        )
    }

    /// Top to bottom, and a second sky that fades in and out over the first. Every one is kept
    /// pale enough by day, and deep enough by night, for the app's text to read on it.
    var colors: (early: [UInt32], late: [UInt32]) {
        switch (condition, dark) {
        case (.clear, false), (.partly, false):
            return ([0x5AA6F8, 0x8EC5FF, 0xCFE6FF, 0xFFE6D6, 0xFFD0B0], [0x4A8FEA, 0x7DB6FA, 0xBBD9FB, 0xF2DCE0, 0xFFC7A8])
        case (.clear, true), (.partly, true):
            return ([0x040819, 0x0A1540, 0x142767, 0x23409A, 0x3B58BE], [0x02040F, 0x070F30, 0x101F58, 0x1B3384, 0x3148A8])
        case (.overcast, false):
            return ([0x97AABF, 0xAEBDCE, 0xC8D3DE, 0xDDE2E8, 0xE8E0DA], [0x899EB6, 0xA2B3C6, 0xBECAD7, 0xD4DAE2, 0xDFD6D0])
        case (.overcast, true):
            return ([0x0A0E18, 0x151B2A, 0x232B3F, 0x343E55, 0x465069], [0x070A12, 0x101522, 0x1C2334, 0x2B3448, 0x3B455C])
        case (.rain, false):
            return ([0x859CB5, 0x9DB0C5, 0xB8C6D5, 0xCCD6E0, 0xD5D8DD], [0x7A92AD, 0x92A6BD, 0xAEBDCD, 0xC2CDD9, 0xCCD0D7])
        case (.rain, true):
            return ([0x070C17, 0x0F192B, 0x1A2942, 0x293C5A, 0x3B5074], [0x050911, 0x0B1321, 0x142135, 0x21314B, 0x304364])
        case (.storm, false):
            return ([0x8592AD, 0x9CA7BD, 0xB5BDCE, 0xC8CBD8, 0xD3CDD4], [0x7986A3, 0x909BB4, 0xAAB2C5, 0xBEC1D0, 0xCAC3CC])
        case (.storm, true):
            return ([0x070818, 0x11112B, 0x1F1E43, 0x312C5C, 0x453D73], [0x04050F, 0x0C0C20, 0x171734, 0x26224A, 0x37305F])
        case (.fog, false):
            return ([0xB4C0CC, 0xC6CFD8, 0xD8DEE4, 0xE6E8EA, 0xEDE8E3], [0xA9B6C3, 0xBCC6D0, 0xCFD6DD, 0xDFE2E5, 0xE7E1DC])
        case (.fog, true):
            return ([0x10141C, 0x1C222D, 0x2C343F, 0x3E4753, 0x4E5763], [0x0C0F16, 0x161B25, 0x242B36, 0x353D49, 0x444D59])
        case (.snow, false):
            return ([0xA3BBD6, 0xBCD0E5, 0xD6E4F1, 0xEAF0F6, 0xF3EFEE], [0x97B1CF, 0xB0C6DE, 0xCBDBEB, 0xE1E9F1, 0xEDE8E8])
        case (.snow, true):
            return ([0x091122, 0x14213B, 0x243556, 0x384C72, 0x4C628A], [0x060C19, 0x0E192E, 0x1B2A47, 0x2D3F62, 0x3F5479])
        }
    }

    struct Cloud {
        /// All in fractions of the screen.
        let x, y, width: CGFloat
        /// Points of drift each way; the sign is which way it sets off.
        let travel: CGFloat
        let seconds: Double
        /// Stretches a cloud flat, into a bank of fog.
        var height: CGFloat = 0.5
        var strength: Float = 1
        /// A grey one, for a heavy sky.
        var heavy = false
    }

    var clouds: [Cloud] {
        let usual = [
            Cloud(x: 0.18, y: 0.22, width: 0.86, travel: 78, seconds: 34),
            Cloud(x: 0.82, y: 0.37, width: 0.62, travel: -64, seconds: 41),
            Cloud(x: 0.5, y: 0.62, width: 1.0, travel: 92, seconds: 38),
            Cloud(x: 0.15, y: 0.84, width: 0.68, travel: -70, seconds: 46),
        ]
        switch condition {
        case .partly:
            return usual
        case .clear:
            return [
                Cloud(x: 0.14, y: 0.3, width: 0.62, travel: 70, seconds: 38, strength: 0.8),
                Cloud(x: 0.84, y: 0.56, width: 0.7, travel: -76, seconds: 43, strength: 0.75),
                Cloud(x: 0.28, y: 0.82, width: 0.6, travel: 64, seconds: 47, strength: 0.8),
            ]
        case .fog:
            return [
                Cloud(x: 0.4, y: 0.18, width: 1.7, travel: 60, seconds: 40, height: 0.2, strength: 0.6),
                Cloud(x: 0.6, y: 0.42, width: 1.9, travel: -70, seconds: 46, height: 0.2, strength: 0.7),
                Cloud(x: 0.4, y: 0.66, width: 1.8, travel: 80, seconds: 43, height: 0.22, strength: 0.8),
                Cloud(x: 0.6, y: 0.88, width: 2.0, travel: -60, seconds: 50, height: 0.24, strength: 0.9),
            ]
        case .overcast, .rain, .storm, .snow:
            let heavy = [
                Cloud(x: 0.7, y: 0.08, width: 1.2, travel: -80, seconds: 44, strength: 0.5, heavy: true),
                Cloud(x: 0.2, y: 0.46, width: 1.1, travel: 86, seconds: 48, strength: 0.4, heavy: true),
                Cloud(x: 0.8, y: 0.74, width: 1.1, travel: -74, seconds: 52, strength: 0.3, heavy: true),
            ]
            return heavy + usual.map {
                Cloud(x: $0.x, y: $0.y, width: $0.width * 1.15, travel: $0.travel, seconds: $0.seconds, strength: condition == .overcast ? 0.7 : 0.5)
            }
        }
    }
}

// MARK: - Drawing

/// The sky as plain layers. Clouds are drawn and softened once, then only moved, and the system
/// moves them outside the app, so the sky costs next to nothing and never stutters with a list.
private struct SkyCanvas: UIViewRepresentable {
    let look: SkyLook

    func makeUIView(context: Context) -> SkyLayerView { SkyLayerView(look: look) }

    func updateUIView(_ view: SkyLayerView, context: Context) { view.show(look) }
}

private final class SkyLayerView: UIView {
    private var look: SkyLook
    private var drawnSize = CGSize.zero

    /// Every sky is timed from the same moment, so moving to another screen does not move the clouds.
    private static let epoch: CFTimeInterval = 1
    /// Slow things need no more than this, and the glass over them is redrawn only as often.
    private static let frames = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)

    init(look: SkyLook) {
        self.look = look
        super.init(frame: .zero)
        clipsToBounds = true
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    func show(_ new: SkyLook) {
        guard new != look else { return }
        let weatherChanged = new.condition != look.condition
        look = new
        guard drawnSize != .zero else { return }
        if weatherChanged {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 1.6
            layer.add(fade, forKey: "weather")
        }
        draw()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != drawnSize, bounds.width > 0, bounds.height > 0 else { return }
        drawnSize = bounds.size
        draw()
    }

    private func draw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }

        let colors = look.colors
        layer.addSublayer(gradient(colors.early))
        let late = gradient(colors.late)
        late.opacity = 0
        animate(late, "opacity", from: 0, to: 1, seconds: 15)
        layer.addSublayer(late)

        let open = look.condition == .clear || look.condition == .partly
        if open, look.dark { addStars() }
        if open { addGlow() }
        look.clouds.forEach(addCloud)
        switch look.condition {
        case .rain, .storm: addRain()
        case .snow: addSnow()
        default: break
        }
        if look.condition == .storm { addLightning() }
    }

    private func gradient(_ colors: [UInt32]) -> CAGradientLayer {
        let sky = CAGradientLayer()
        sky.frame = bounds
        sky.colors = colors.map { UIColor(hex: $0).cgColor }
        return sky
    }

    /// Back and forth for ever, unless Reduce Motion is on.
    private func animate(_ target: CALayer, _ key: String, from: CGFloat, to: CGFloat, seconds: Double) {
        guard !look.still else { return }
        let move = CABasicAnimation(keyPath: key)
        move.fromValue = from
        move.toValue = to
        move.duration = seconds
        move.autoreverses = true
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        run(move, on: target, key: key)
    }

    private func run(_ animation: CAAnimation, on target: CALayer, key: String) {
        animation.beginTime = SkyLayerView.epoch
        animation.repeatCount = .infinity
        // Otherwise the sky stops for good when the app goes to the background.
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = SkyLayerView.frames
        target.add(animation, forKey: key)
    }

    // MARK: Clouds

    private func addCloud(_ cloud: SkyLook.Cloud) {
        let puff = CALayer()
        let width = bounds.width * cloud.width
        puff.contents = cloud.heavy ? SkyArt.heavyCloud : SkyArt.cloud
        puff.bounds = CGRect(x: 0, y: 0, width: width, height: width * cloud.height)
        puff.position = CGPoint(x: bounds.width * cloud.x, y: bounds.height * cloud.y)
        // By night a cloud is only a paler patch; a heavy one is a darker patch either way.
        puff.opacity = cloud.strength * (cloud.heavy ? 0.7 : look.dark ? 0.13 : 0.9)
        animate(puff, "transform.translation.x", from: -cloud.travel * 0.7, to: cloud.travel, seconds: cloud.seconds / look.pace)
        animate(puff, "transform.translation.y", from: -7, to: 9, seconds: cloud.seconds * 0.43)
        animate(puff, "transform.scale", from: 0.96, to: 1.09, seconds: cloud.seconds * 0.61)
        layer.addSublayer(puff)
    }

    // MARK: Sun, moon and stars

    /// A soft light high in the sky, slowly breathing: warm by day, cool by night.
    private func addGlow() {
        let glow = CAGradientLayer()
        let color = UIColor(hex: look.dark ? 0xA9C3FF : 0xFFF3CF)
        let strength: CGFloat = (look.dark ? 0.16 : 0.75) * (look.condition == .clear ? 1 : 0.55)
        glow.type = .radial
        glow.colors = [color.withAlphaComponent(strength).cgColor, color.withAlphaComponent(strength * 0.35).cgColor, color.withAlphaComponent(0).cgColor]
        glow.locations = [0, 0.35, 1]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        let side = bounds.width * 1.2
        glow.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        glow.position = CGPoint(x: bounds.width * 0.86, y: bounds.height * 0.1)
        animate(glow, "transform.scale", from: 0.88, to: 1.14, seconds: 9)
        layer.addSublayer(glow)
    }

    private func addStars() {
        for (field, seconds) in [(0, 3.4), (1, 5.1), (2, 7.3)] {
            let stars = CALayer()
            stars.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height * 0.7)
            stars.contents = SkyArt.stars(field: field, size: stars.bounds.size)
            stars.contentsScale = 2
            stars.opacity = 0.7
            animate(stars, "opacity", from: 0.25, to: 0.95, seconds: seconds)
            layer.addSublayer(stars)
        }
        guard !look.still, look.condition == .clear else { return }
        // A shooting star, now and then.
        let streak = CAGradientLayer()
        streak.colors = [UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.withAlphaComponent(0.9).cgColor]
        streak.startPoint = CGPoint(x: 0, y: 0.5)
        streak.endPoint = CGPoint(x: 1, y: 0.5)
        streak.bounds = CGRect(x: 0, y: 0, width: 80, height: 1.2)
        streak.opacity = 0
        streak.transform = CATransform3DMakeRotation(.pi / 8, 0, 0, 1)
        let start = CGPoint(x: bounds.width * 0.1, y: bounds.height * 0.12)
        let path = CAKeyframeAnimation(keyPath: "position")
        path.values = [start, CGPoint(x: start.x + 260, y: start.y + 108), CGPoint(x: start.x + 260, y: start.y + 108)].map(NSValue.init(cgPoint:))
        path.keyTimes = [0, 0.04, 1]
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0, 0.9, 0, 0]
        light.keyTimes = [0, 0.015, 0.04, 1]
        let flight = CAAnimationGroup()
        flight.animations = [path, light]
        flight.duration = 23
        run(flight, on: streak, key: "flight")
        layer.addSublayer(streak)
    }

    // MARK: Rain, snow and lightning

    /// Moves a tiled drawing by exactly one tile, over and over, so it never seems to jump.
    private func addFalling(_ tile: UIImage, sideways: CGFloat, seconds: Double, strength: Float) {
        let fall = CALayer()
        let size = tile.size
        fall.frame = CGRect(x: 0, y: -size.height, width: bounds.width + size.width, height: bounds.height + size.height * 2)
        fall.backgroundColor = UIColor(patternImage: tile).cgColor
        fall.opacity = strength
        if !look.still {
            let move = CABasicAnimation(keyPath: "transform.translation")
            move.fromValue = NSValue(cgSize: .zero)
            move.toValue = NSValue(cgSize: CGSize(width: -size.width * sideways, height: size.height))
            move.duration = seconds
            run(move, on: fall, key: "fall")
        }
        layer.addSublayer(fall)
    }

    private func addRain() {
        let heavy = look.condition == .storm
        addFalling(SkyArt.rain(near: false, dark: look.dark), sideways: 1, seconds: heavy ? 0.9 : 1.2, strength: 0.35)
        addFalling(SkyArt.rain(near: true, dark: look.dark), sideways: 1, seconds: heavy ? 0.6 : 0.8, strength: heavy ? 0.5 : 0.36)
    }

    private func addSnow() {
        addFalling(SkyArt.snow(near: false), sideways: 0, seconds: 17, strength: look.dark ? 0.5 : 0.8)
        addFalling(SkyArt.snow(near: true), sideways: 1, seconds: 13, strength: look.dark ? 0.7 : 1)
    }

    /// One slow brightening every so often: never a flicker.
    private func addLightning() {
        guard !look.still else { return }
        let flash = CALayer()
        flash.frame = bounds
        flash.backgroundColor = UIColor.white.cgColor
        flash.opacity = 0
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0, look.dark ? 0.13 : 0.3, 0, 0]
        light.keyTimes = [0, 0.012, 0.06, 1]
        light.duration = 17
        run(light, on: flash, key: "flash")
        layer.addSublayer(flash)
    }
}

/// The sky's few drawings, each made once.
private enum SkyArt {
    static let cloud = puff(.white)
    static let heavyCloud = puff(UIColor(hex: 0x56677F))

    /// Three soft ovals run together, with room round them for the blur.
    private static func puff(_ color: UIColor) -> CGImage? {
        let size = CGSize(width: 360, height: 180)
        let drawn = image(size, scale: 1) { context in
            color.setFill()
            for oval in [
                CGRect(x: 30, y: 72, width: 300, height: 76),
                CGRect(x: 80, y: 34, width: 138, height: 92),
                CGRect(x: 190, y: 50, width: 102, height: 70),
            ] { context.fillEllipse(in: oval) }
        }
        guard let source = drawn.cgImage else { return nil }
        let input = CIImage(cgImage: source)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input
        blur.radius = 13
        return blur.outputImage.flatMap { CIContext().createCGImage($0, from: input.extent) } ?? source
    }

    private static func image(_ size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }
    }

    /// The same "random" numbers every time, so every screen has the same stars.
    private struct Scatter: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 29)
        }
    }

    private static let kept = NSCache<NSString, UIImage>()

    private static func keep(_ name: String, _ make: () -> UIImage) -> UIImage {
        if let image = kept.object(forKey: name as NSString) { return image }
        let image = make()
        kept.setObject(image, forKey: name as NSString)
        return image
    }

    static func stars(field: Int, size: CGSize) -> CGImage? {
        keep("stars \(field) \(size)") {
            image(size, scale: 2) { context in
                var scatter = Scatter(state: UInt64(field + 1) &* 7919)
                UIColor.white.setFill()
                for _ in 0..<26 {
                    let y = CGFloat.random(in: 0...1, using: &scatter)
                    let side = CGFloat.random(in: 0.8...2.1, using: &scatter)
                    // Fainter toward the horizon.
                    context.setAlpha((1 - y) * 0.9 + 0.05)
                    context.fillEllipse(in: CGRect(x: .random(in: 0...size.width, using: &scatter), y: y * size.height, width: side, height: side))
                }
            }
        }.cgImage
    }

    static func rain(near: Bool, dark: Bool) -> UIImage {
        keep("rain \(near) \(dark)") {
            let size = CGSize(width: near ? 100 : 80, height: near ? 420 : 340)
            return image(size, scale: 2) { context in
                var scatter = Scatter(state: near ? 31 : 17)
                context.setStrokeColor(UIColor(hex: dark ? 0xC9DAF5 : 0xFFFFFF).cgColor)
                context.setLineCap(.round)
                for _ in 0..<(near ? 7 : 10) {
                    let length = CGFloat.random(in: near ? 20...32 : 10...18, using: &scatter)
                    let lean = length * size.width / size.height
                    // Kept off the edges, so no drop is cut where two tiles meet.
                    let x = CGFloat.random(in: lean + 2...size.width - 2, using: &scatter)
                    let y = CGFloat.random(in: 2...size.height - length - 2, using: &scatter)
                    context.setLineWidth(near ? 1.1 : 0.7)
                    context.setAlpha(.random(in: 0.35...0.8, using: &scatter))
                    // A layer tiles its pattern upside down, so the drop is drawn leaning the other way.
                    context.move(to: CGPoint(x: x - lean, y: y))
                    context.addLine(to: CGPoint(x: x, y: y + length))
                    context.strokePath()
                }
            }
        }
    }

    static func snow(near: Bool) -> UIImage {
        keep("snow \(near)") {
            let size = near ? CGSize(width: 150, height: 420) : CGSize(width: 130, height: 340)
            return image(size, scale: 2) { context in
                var scatter = Scatter(state: near ? 53 : 41)
                UIColor.white.setFill()
                for _ in 0..<(near ? 9 : 14) {
                    let side = CGFloat.random(in: near ? 3...5 : 1.5...2.8, using: &scatter)
                    context.setAlpha(.random(in: 0.5...0.95, using: &scatter))
                    context.fillEllipse(in: CGRect(
                        x: .random(in: 1...size.width - side - 1, using: &scatter),
                        y: .random(in: 1...size.height - side - 1, using: &scatter), width: side, height: side
                    ))
                }
            }
        }
    }
}

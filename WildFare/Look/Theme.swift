import SwiftUI
import UIKit

/// The app's look: colours, type and the handful of shapes every screen shares.
/// Light values come first; each colour has a dark partner so the app follows the system setting.
enum Theme {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    private static func dynamic(_ light: UInt32, _ lightAlpha: CGFloat, _ dark: UInt32, _ darkAlpha: CGFloat) -> Color {
        Color(UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            return UIColor(hex: isDark ? dark : light).withAlphaComponent(isDark ? darkAlpha : lightAlpha)
        })
    }

    /// Main text: navy on the day sky, near white on the night one.
    static let ink = dynamic(0x0A1F44, 0xEEF3FF)
    /// Secondary text. The ink, quieter, so it sits on glass over any part of the sky.
    static let muted = dynamic(0x0A1F44, 0.74, 0xEEF3FF, 0.72)
    /// A flat stand-in for the sky, where a plain colour is needed.
    static let map = dynamic(0xCFE6FF, 0x0A1540)
    static let mapDot = dynamic(0xFFFFFF, 0.55, 0xFFFFFF, 0.2)
    /// The land on the drawn map: a pale pane.
    static let mapLand = dynamic(0xFFFFFF, 0.5, 0xFFFFFF, 0.16)
    /// A solid surface: the ring round a dot, a small label that must stay readable.
    static let sheet = dynamic(0xFFFFFF, 0x13224D)
    /// A light wash for a block that sits on glass or straight on the sky.
    static let card = dynamic(0xFFFFFF, 0.3, 0xFFFFFF, 0.1)
    static let line = dynamic(0x0A1F44, 0.12, 0xFFFFFF, 0.16)
    static let outline = dynamic(0x0A1F44, 0.3, 0xFFFFFF, 0.34)
    /// Things to tap. The same as the ink: this look has one colour and one accent.
    static let accent = dynamic(0x0A1F44, 0xEEF3FF)
    /// The system tint: filled buttons and switches put white on it, so it cannot be the pale night ink.
    static let tint = dynamic(0x0A1F44, 0x5B8CFF)
    /// The one accent: GoWild fares, low seats, things to notice.
    /// Whichever accent is chosen in Settings; the name is from when it was only orange.
    /// Failures and losses: always this, whatever accent is chosen.
    static let warning = dynamic(0xB8380A, 0xFFA06E)
    static let ember = Accent.live()

    /// Three seats or fewer is a nudge to hurry, the same on every screen.
    static func isLow(_ seats: Int?) -> Bool { seats.map { (1...3).contains($0) } ?? false }
    static func seats(_ count: Int?) -> Color { isLow(count) ? ember : muted }
    static let sand = Accent.live(lightAlpha: 0.22, darkAlpha: 0.25)
    static let noteFill = Accent.live(lightAlpha: 0.12, darkAlpha: 0.2)
    static let noteInk = Accent.live()
    /// Text on an ink-filled button, so it flips with the ink.
    static let onInk = dynamic(0xFFFFFF, 0x0A1F44)

    // The day bar keeps its own colours in both appearances: it is a picture of the sky.
    static let night = Color(UIColor(hex: 0x1B2B4A))
    static let dusk = Color(UIColor(hex: 0xF6A45C))
    static let day = Color(UIColor(hex: 0xCFE6F5))

    static let sheetRadius: CGFloat = 24
    static let cardRadius: CGFloat = 16
    static let glassRadius: CGFloat = 24
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - Type

extension View {
    /// "PLAN", "LATEST REPORT": the small spaced capitals over a group.
    func capsLabel(_ color: Color = Theme.muted) -> some View {
        font(.caption2.weight(.medium))
            .tracking(2)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }

    /// The page colour behind a `List` or `Form`, in place of the system grey.
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            // The system's grey is too faint on the sky for headings and notes.
            .foregroundStyle(Theme.ink, Theme.muted)
            // Pickers and links in rows wear the ink, as in the day look, not the night's blue tint.
            .tint(Theme.accent)
            .modifier(SkyScrollEdge())
            .skyBackground()
            // When this screen is a sheet, the sheet is sky and glass too, not a system card.
            .presentationBackground { SkyBackground() }
            .presentationCornerRadius(36)
    }
}

// MARK: - Buttons

/// The one filled action on a screen: "Find GoWild seats".
struct PrimaryButtonStyle: ButtonStyle {
    /// Off inside a list, whose rows would cut the shadow square.
    var lifted = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.serif(.title3))
            .foregroundStyle(Theme.onInk)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Theme.ink.opacity(lifted ? 0.3 : 0), radius: 12, y: 8)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.1) : Motion.press, value: configuration.isPressed)
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

/// A dark, compact action: "Book".
struct InkButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.serif(.subheadline, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(Theme.onInk)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.1) : Motion.press, value: configuration.isPressed)
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

/// The quiet partner of `InkButtonStyle`: "Watch".
struct OutlineButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.serif(.subheadline, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .glass(radius: 12, interactive: true)
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.1) : Motion.press, value: configuration.isPressed)
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

extension Theme {
    /// White text sits on this, so it stays the deep blue in both appearances.
    static let accentFill = Color(UIColor { traits in
        UIColor(hex: traits.userInterfaceStyle == .dark ? 0x2B4AA0 : 0x0A1F44)
    })
}

// MARK: - Map backdrop

/// The dotted ground of the map: a flat colour with a dot every 14 points.
struct DotGrid: View {
    var body: some View {
        Canvas { context, size in
            var y: CGFloat = 2
            while y < size.height {
                var x: CGFloat = 2
                while x < size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)), with: .color(Theme.mapDot))
                    x += 14
                }
                y += 14
            }
        }
        .background(Theme.map)
        .accessibilityHidden(true)
    }
}

/// The small plane drawn on a route, pointing up until rotated.
struct PlaneGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        // Drawn in a 22 x 22 box centred on the origin, then fitted to `rect`.
        let points: [(CGFloat, CGFloat)] = [
            (0, -9), (3, -2), (11, 3), (11, 5), (3, 3), (3, 8), (6, 10), (6, 12),
            (0, 10.5), (-6, 12), (-6, 10), (-3, 8), (-3, 3), (-11, 5), (-11, 3), (-3, -2),
        ]
        let scale = min(rect.width, rect.height) / 22
        var path = Path()
        for (index, point) in points.enumerated() {
            let spot = CGPoint(x: rect.midX + point.0 * scale, y: rect.midY + point.1 * scale)
            if index == 0 { path.move(to: spot) } else { path.addLine(to: spot) }
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Cards

extension View {
    /// A pane of glass with content on it.
    func themeCard(padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(radius: Theme.cardRadius)
    }
}

// MARK: - Day bar

enum DayClock {
    /// Minutes after midnight for an airport-local time such as "08:52 PM".
    static func minutes(_ time: String?) -> Int? {
        guard let time else { return nil }
        let parts = time.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == ":" || $0 == " " })
        guard parts.count == 3, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (1...12).contains(hour), (0..<60).contains(minute) else { return nil }
        let half = parts[2].uppercased()
        guard half == "AM" || half == "PM" else { return nil }
        return (hour % 12 + (half == "PM" ? 12 : 0)) * 60 + minute
    }
}

// MARK: - Small pieces

/// A way into one of the planning tools: a small word in capitals over a title, on glass.
struct StampLabel: View {
    let caps: String
    let title: String
    var color: Color = Theme.muted
    /// Kept so call sites read as before; the tiles no longer tilt.
    var tilt: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(caps).capsLabel(color)
                .lineLimit(1)
            Text(title)
                .font(.serif(.subheadline))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
        .glass(radius: 16, interactive: true)
        .contentShape(Rectangle())
    }
}

/// A short remark that needs noticing: "Only 2 seats left."
struct NoteChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(Theme.noteInk)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Theme.noteFill, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The numbered dot that ties a card to its pin on the map.
struct NumberBadge: View {
    let number: Int
    var size: CGFloat = 22
    /// Grows with the reader's text size.
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1

    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.55 * scale, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.white)
            .frame(minWidth: size * scale, minHeight: size * scale)
            .background(Theme.accentFill, in: Capsule())
    }
}

/// Lays views out left to right and wraps to a new line when the row is full, like words.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = proposal.width ?? rows.width
        return CGSize(width: width.isFinite ? width : rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(subviews, width: bounds.width)
        for (index, origin) in rows.origins.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(width: bounds.width, height: nil)
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], width: CGFloat, height: CGFloat) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (origins, widest, y + rowHeight)
    }
}

/// A soft swell that passes through a placeholder's own shapes, like a cloud's shadow, to say it is
/// loading. It only deepens what is already drawn, so nothing crosses the glass between the shapes.
private struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rest = 0.5

    /// A strip three times as wide as the placeholder. The swell is in its middle third, so the
    /// strip starts and ends on an even tone and the loop has no seam.
    private static let strip = Gradient(stops: (0...16).map { step in
        let along = Double(step) / 16
        let swell = (1 - cos(along * 2 * .pi)) / 2
        return .init(color: .black.opacity(swell), location: (1 + along) / 3)
    })

    func body(content: Content) -> some View {
        content.mask {
            if reduceMotion {
                Color.black.opacity(0.75)
            } else {
                GeometryReader { proxy in
                    ShimmerStrip(gradient: Self.strip, width: proxy.size.width)
                        // A new width starts the loop afresh; the old one would run off the strip.
                        .id(proxy.size.width)
                }
                // Whatever the strip is doing, the shapes stay visible.
                .background(Color.black.opacity(Self.rest))
            }
        }
    }
}

private struct ShimmerStrip: View {
    let gradient: Gradient
    let width: CGFloat
    @State private var swept = false

    var body: some View {
        LinearGradient(gradient: gradient, startPoint: .leading, endPoint: .trailing)
            .frame(width: width * 3)
            .offset(x: swept ? 0 : -2 * width)
            // Only the strip moves; nothing else picks this animation up.
            .animation(.easeInOut(duration: 2.4).repeatForever(autoreverses: false), value: swept)
            .onAppear { swept = true }
            .onDisappear { swept = false }
    }
}

extension View {
    func shimmer() -> some View { modifier(Shimmer()) }
}

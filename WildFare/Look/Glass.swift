import SwiftUI
import UIKit

// MARK: - Glass

extension View {
    /// A pane of clear glass behind this view. Real Liquid Glass where the system has it; a
    /// thin material with a lit rim on older systems.
    @ViewBuilder
    func glass(radius: CGFloat = Theme.glassRadius, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            // Interactive glass bends and lights up under a finger.
            glassEffect(interactive ? .clear.interactive() : .clear, in: .rect(cornerRadius: radius, style: .continuous))
        } else {
            background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(GlassRim(radius: radius))
        }
    }

    /// Frosted glass, for a card that floats over a busy page and has to stay readable.
    @ViewBuilder
    func frostedGlass(radius: CGFloat) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: .rect(cornerRadius: radius, style: .continuous))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(GlassRim(radius: radius))
        }
    }

    /// A card: a thin wash of light over the sky with a hairline edge. Glass is kept for the
    /// controls that float above the cards.
    func skyCard(radius: CGFloat) -> some View {
        background(Theme.skyCard, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.skyCardEdge, lineWidth: 0.75)
                    .allowsHitTesting(false)
            )
    }

    /// A glass capsule, for small floating controls.
    @ViewBuilder
    func glassCapsule(interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .clear.interactive() : .clear, in: .capsule)
        } else {
            background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 1))
        }
    }

    /// Puts the sky behind a screen.
    func skyBackground() -> some View {
        background { SkyBackground() }
    }
}

/// The title of a long sheet on a pane of its own. The system's bar smokes the sky and turns the
/// title white when blue scrolls under it; frosted glass keeps it in ink.
struct GlassTitle: ViewModifier {
    let title: String

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .scrollEdgeEffectHidden(true, for: .top)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(.serif(.headline))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .glassEffect(.regular, in: .capsule)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
        } else {
            content
        }
    }
}

/// The top of a scrolling page on the sky. Once the page moves it slides away under sky, as it
/// does on the home screen; the system's own bar would go grey.
struct SkyScrollEdge: ViewModifier {
    @State private var scrolled = false

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .scrollEdgeEffectHidden(true, for: .top)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > 8
                } action: { _, moved in
                    withAnimation(.easeOut(duration: 0.2)) { scrolled = moved }
                }
                .overlay(alignment: .top) {
                    SkyTopFade().opacity(scrolled ? 1 : 0)
                }
        } else {
            content
        }
    }
}

/// `SkyScrollEdge` with a title that stays in ink whatever scrolls under it.
struct SkyTitle: ViewModifier {
    let title: String

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .modifier(SkyScrollEdge())
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(.serif(.headline))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
        } else {
            content
        }
    }
}

/// The glint on the edge of a pane: bright where the light catches it, top left and bottom
/// right, and almost nothing in between.
private struct GlassRim: View {
    let radius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.95), location: 0),
                        .init(color: .white.opacity(0.08), location: 0.32),
                        .init(color: .white.opacity(0.04), location: 0.62),
                        .init(color: .white.opacity(0.7), location: 1),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ),
                lineWidth: 1.2
            )
            .allowsHitTesting(false)
    }
}

// MARK: - Type

extension Font {
    /// Times, fares and airport codes: thin for the large sizes, light below that so small
    /// figures stay readable over the sky.
    static func figure(_ style: Font.TextStyle) -> Font {
        switch style {
        case .largeTitle, .title, .title2: return .system(style, design: .default, weight: .thin)
        default: return .system(style, design: .default, weight: .light)
        }
    }
}

extension View {
    /// The soft details: "Nonstop", "2 seats left", a date under a headline.
    func aside(_ style: Font.TextStyle = .footnote, color: Color = Theme.muted) -> some View {
        font(.serif(style)).italic().foregroundStyle(color)
    }
}

/// A list whose rows are pale panes over the sky instead of solid system fills.
/// A row can still set its own background; the nearest one wins.
struct SkyList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List {
            Group { content }.listRowBackground(Theme.card)
        }
    }
}

/// The same for forms.
struct SkyForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            Group { content }.listRowBackground(Theme.card)
        }
    }
}

/// A list section under the small spaced capitals every other group has.
struct SkySection<Content: View, Footer: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer = { EmptyView() }) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        Section {
            content
        } header: {
            Text(title).capsLabel()
        } footer: {
            footer
        }
    }
}

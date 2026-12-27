import SwiftUI

/// The phone app's night colours and type, on the watch's black.
enum WatchTheme {
    static let ink = Color(red: 0xEE / 255, green: 0xF3 / 255, blue: 1)
    static let muted = ink.opacity(0.72)
    static let line = Color.white.opacity(0.16)
    static let gold = Color(red: 1, green: 0xD1 / 255, blue: 0x66 / 255)
}

extension Font {
    /// Names and headlines.
    static func serif(_ style: Font.TextStyle) -> Font { .system(style, design: .serif, weight: .regular) }

    /// Times: thin when large, light below that so they stay readable.
    static func figure(_ style: Font.TextStyle) -> Font {
        switch style {
        case .largeTitle, .title: return .system(style, design: .default, weight: .thin)
        default: return .system(style, design: .default, weight: .light)
        }
    }
}

extension View {
    /// The soft details.
    func aside(_ style: Font.TextStyle = .footnote, color: Color = WatchTheme.muted) -> some View {
        font(.serif(style)).italic().foregroundStyle(color)
    }

    /// The small spaced capitals over a group.
    func capsLabel(_ color: Color = WatchTheme.muted) -> some View {
        font(.caption2.weight(.medium)).tracking(1.5).textCase(.uppercase).foregroundStyle(color)
    }
}

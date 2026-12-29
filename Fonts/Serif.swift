import SwiftUI
import CoreText
#if canImport(UIKit)
import UIKit
#endif

/// Newsreader, the app's serif, for names, headlines and asides. This folder is in every
/// target, so the app, its widgets, the share sheet and the watch all carry the same files.
/// The font is under the SIL Open Font License; the license travels with it in
/// Newsreader-OFL.txt.
enum Serif {
    static let family = "Newsreader"

    /// Loads the bundled files into this process once. A missing or broken file stops the
    /// app at launch rather than drawing every name in a fallback font. The Info.plists also
    /// list the files under UIAppFonts (the route WidgetKit documents), so in those targets
    /// the system has usually registered them already.
    static let loaded: Void = {
        for name in ["Newsreader", "Newsreader-Italic"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else {
                preconditionFailure("\(name).ttf is missing from \(Bundle.main.bundleURL.lastPathComponent)")
            }
            var error: Unmanaged<CFError>?
            guard CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) else {
                let failure = error!.takeRetainedValue()
                // Already registered through UIAppFonts: the font is there, which is all
                // this needs. Any other error stops the app.
                if CFErrorGetCode(failure) == CTFontManagerError.alreadyRegistered.rawValue { continue }
                preconditionFailure("Couldn't load \(name).ttf: \(failure)")
            }
        }
    }()

    #if os(watchOS)
    /// The watch's current size for a text style. The default size differs by watch model,
    /// so this reads the size now and fixes it, rather than scaling from a guessed default.
    static func currentSize(_ style: Font.TextStyle) -> CGFloat {
        let ui: UIFont.TextStyle
        switch style {
        case .largeTitle: ui = .largeTitle
        case .title: ui = .title1
        case .title2: ui = .title2
        case .title3: ui = .title3
        case .headline: ui = .headline
        case .subheadline: ui = .subheadline
        case .callout: ui = .callout
        case .footnote: ui = .footnote
        case .caption: ui = .caption1
        case .caption2: ui = .caption2
        default: ui = .body
        }
        return UIFont.preferredFont(forTextStyle: ui).pointSize
    }
    #else
    /// The iPhone's size for a text style at the default text size. SwiftUI scales it from
    /// there with the reader's Dynamic Type setting (`relativeTo:`).
    static func defaultSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17 // body, headline
        }
    }
    #endif

    /// Small sizes go one step heavier: Newsreader's regular gets thin over the sky below
    /// about 13 points, the italic most of all.
    static func weight(_ weight: Font.Weight, for style: Font.TextStyle) -> Font.Weight {
        guard weight == .regular else { return weight }
        switch style {
        case .footnote, .caption, .caption2: return .medium
        default: return weight
        }
    }

    #if canImport(UIKit) && !os(watchOS)
    /// The same face for UIKit, for the navigation bar titles. The weight goes straight to
    /// the font's weight axis: matching by trait would turn Light into ExtraLight.
    static func uiFont(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
        _ = loaded
        let axis: Int
        switch weight {
        case .light: axis = 300
        case .regular: axis = 400
        case .medium: axis = 500
        case .semibold: axis = 600
        default: preconditionFailure("No Newsreader weight set up for \(weight)")
        }
        let wght = 0x77676874 // 'wght'
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: family,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wght: axis],
        ])
        return UIFont(descriptor: descriptor, size: UIFont.preferredFont(forTextStyle: style).pointSize)
    }
    #endif
}

extension Font {
    /// Names and headlines, in Newsreader, sized by text style.
    static func serif(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        _ = Serif.loaded
        #if os(watchOS)
        let font = Font.custom(Serif.family, fixedSize: Serif.currentSize(style))
        #else
        let font = Font.custom(Serif.family, size: Serif.defaultSize(style), relativeTo: style)
        #endif
        return font.weight(Serif.weight(weight, for: style))
    }

    /// Newsreader at a fixed size, for labels drawn on maps that must not grow with Dynamic Type.
    static func serif(fixedSize size: CGFloat, weight: Font.Weight = .regular) -> Font {
        _ = Serif.loaded
        return .custom(Serif.family, fixedSize: size).weight(size < 13 && weight == .regular ? .medium : weight)
    }
}

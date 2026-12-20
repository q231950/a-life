import ALifeClient
import SwiftUI
#if os(macOS)
import AppKit
#endif

extension EnvironmentValues {
    /// How big the app's words are, as a share of their usual size
    /// (`TextScale`). Only the Mac app changes it; elsewhere it stays 1.
    @Entry public var textScale: Double = TextScale.normal
}

extension Font {
    /// The font for `style` at `scale` times its usual size. At the usual
    /// size, and on every platform but the Mac, it is the text style
    /// itself, so nothing changes there. On a Mac, text styles keep the
    /// same size whatever the system's settings, so a bigger or smaller
    /// size is a system font of the style's size times `scale`.
    public static func scaled(
        _ style: Font.TextStyle,
        by scale: Double,
        weight: Font.Weight? = nil,
        design: Font.Design? = nil
    ) -> Font {
        #if os(macOS)
        if !TextScale.isNormal(scale) {
            let size = NSFont.preferredFont(forTextStyle: style.appKitStyle).pointSize
            return .system(
                size: size * CGFloat(TextScale.clamped(scale)),
                weight: weight ?? style.usualWeight,
                design: design
            )
        }
        #endif
        return .system(style, design: design, weight: weight)
    }
}

extension View {
    /// Sets the font to `style`, at the size you picked with Command-Plus
    /// and Command-Minus on a Mac. Use it in place of `.font(_:)` for
    /// everything written in the app's panels and sheets.
    public func scaledFont(
        _ style: Font.TextStyle,
        weight: Font.Weight? = nil,
        design: Font.Design? = nil
    ) -> some View {
        modifier(ScaledFont(style: style, weight: weight, design: design))
    }
}

/// Sets a text style's font at the size in the environment's `textScale`.
private struct ScaledFont: ViewModifier {
    @Environment(\.textScale) private var scale
    let style: Font.TextStyle
    let weight: Font.Weight?
    let design: Font.Design?

    func body(content: Content) -> some View {
        content.font(.scaled(style, by: scale, weight: weight, design: design))
    }
}

#if os(macOS)
extension Font.TextStyle {
    /// The same style as AppKit names it, for its size.
    fileprivate var appKitStyle: NSFont.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .body: return .body
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        @unknown default: return .body
        }
    }

    /// How heavy the style's font is on a Mac, so a bigger one looks the
    /// same, only bigger.
    fileprivate var usualWeight: Font.Weight {
        switch self {
        case .headline: return .bold
        case .caption2: return .medium
        default: return .regular
        }
    }
}

/// The View menu's Make Text Bigger (Command-Plus), Make Text Smaller
/// (Command-Minus) and Make Text Normal Size (Command-0), which step the
/// app's words through `TextScale.levels`. The a*life sign on top of the
/// office doesn't change: it is part of the building.
public struct TextSizeCommands: Commands {
    @Binding var scale: Double

    public init(scale: Binding<Double>) {
        _scale = scale
    }

    public var body: some Commands {
        CommandGroup(after: .toolbar) {
            Section {
                Button("Make Text Bigger") { scale = TextScale.bigger(than: scale) }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(!TextScale.canGrow(scale))
                Button("Make Text Smaller") { scale = TextScale.smaller(than: scale) }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!TextScale.canShrink(scale))
                Button("Make Text Normal Size") { scale = TextScale.normal }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(TextScale.isNormal(scale))
            }
        }
    }
}

/// Lets Command-= make the words bigger too, as it does in other Mac apps:
/// it is the key with + on it, without Shift. An invisible button in the
/// window, since a menu item takes only one shortcut.
public struct BiggerTextShortcut: View {
    @Binding var scale: Double

    public init(scale: Binding<Double>) {
        _scale = scale
    }

    public var body: some View {
        Button("Make Text Bigger") { scale = TextScale.bigger(than: scale) }
            .keyboardShortcut("=", modifiers: .command)
            .buttonStyle(.plain)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }
}
#endif

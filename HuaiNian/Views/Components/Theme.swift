import SwiftUI
import UIKit

/// Warm photo-album palette: cream paper by day, dark walnut by night.
enum Theme {
    static let paper = dynamic(light: UIColor(red: 0.975, green: 0.957, blue: 0.925, alpha: 1),
                               dark: UIColor(red: 0.075, green: 0.068, blue: 0.062, alpha: 1))
    static let card = dynamic(light: .white,
                              dark: UIColor(red: 0.135, green: 0.125, blue: 0.115, alpha: 1))
    static let placeholder = dynamic(light: UIColor(red: 0.91, green: 0.885, blue: 0.85, alpha: 1),
                                     dark: UIColor(red: 0.2, green: 0.185, blue: 0.17, alpha: 1))
    static let ink = dynamic(light: UIColor(red: 0.17, green: 0.14, blue: 0.12, alpha: 1),
                             dark: UIColor(red: 0.95, green: 0.92, blue: 0.88, alpha: 1))
    static let muted = dynamic(light: UIColor(red: 0.45, green: 0.41, blue: 0.37, alpha: 1),
                               dark: UIColor(red: 0.68, green: 0.64, blue: 0.6, alpha: 1))
    static let accent = Color(red: 0.80, green: 0.42, blue: 0.27)
    static let accentLight = Color(red: 0.98, green: 0.72, blue: 0.55)
    static let accentDeep = Color(red: 0.45, green: 0.2, blue: 0.24)

    static let heroGradient = LinearGradient(colors: [accent, accentDeep],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)

    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

extension Font {
    /// Serif display face for titles, like captions in an album.
    static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.vertical, compact ? 12 : 16)
            .padding(.horizontal, 18)
            .background(Theme.heroGradient, in: Capsule())
            .shadow(color: Theme.accent.opacity(0.3), radius: 10, y: 5)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.vertical, 12)
            .padding(.horizontal, 13)
            .background(Theme.card, in: Capsule())
            .overlay(Capsule().stroke(Theme.ink.opacity(0.08)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

struct GlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.vertical, 12)
            .padding(.horizontal, 18)
            .background(.white.opacity(configuration.isPressed ? 0.25 : 0.15), in: Capsule())
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// Rounded card used for form sections.
struct CardSection<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.muted)
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 10, y: 4)
    }
}

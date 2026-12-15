import SwiftUI

/// Visual styling tokens for OpenNotchy's Liquid Glass Dynamic Island aesthetic.
public enum NotchTheme {
    public static let islandBackground = Color.black.opacity(0.92)
    public static let glassHighlight = Color.white.opacity(0.14)
    public static let glassBorder = Color.white.opacity(0.18)
    public static let cardSurface = Color.white.opacity(0.08)
    public static let cardSurfaceHover = Color.white.opacity(0.13)
    public static let primaryText = Color.white
    public static let secondaryText = Color.white.opacity(0.68)
    public static let tertiaryText = Color.white.opacity(0.45)

    public static let accentBlue = Color(red: 0.28, green: 0.62, blue: 1.0)
    public static let accentGreen = Color(red: 0.22, green: 0.85, blue: 0.48)
    public static let accentOrange = Color(red: 1.0, green: 0.62, blue: 0.2)
    public static let accentRed = Color(red: 1.0, green: 0.32, blue: 0.36)
    public static let accentPurple = Color(red: 0.68, green: 0.45, blue: 1.0)

    public static let springAnimation: Animation = .spring(response: 0.34, dampingFraction: 0.78, blendDuration: 0.1)
    public static let quickSpring: Animation = .spring(response: 0.22, dampingFraction: 0.82)
}

public struct GlassCardModifier: ViewModifier {
    public var cornerRadius: CGFloat

    public init(cornerRadius: CGFloat = 14) {
        self.cornerRadius = cornerRadius
    }

    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(NotchTheme.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(NotchTheme.glassBorder, lineWidth: 0.75)
                    )
            )
    }
}

public extension View {
    func notchGlassCard(cornerRadius: CGFloat = 14) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
    }
}

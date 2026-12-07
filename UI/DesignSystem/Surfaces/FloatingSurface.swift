import SwiftUI

/// Applies a sleek dark Liquid Glass surface (macOS 26+) when enabled, or a clean dark card
/// surface when toggled off. Controlled by `@AppStorage("useLiquidGlass")`.
struct FloatingSurface: ViewModifier {
    var enabled: Bool = true
    var cornerRadius: CGFloat = Radius.medium

    func body(content: Content) -> some View {
        if enabled {
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                content
                    .background(Color(red: 0.09, green: 0.09, blue: 0.12).opacity(0.62), in: .rect(cornerRadius: cornerRadius))
                    .glassEffect(.regular.tint(Color(red: 0.11, green: 0.10, blue: 0.16).opacity(0.40)), in: .rect(cornerRadius: cornerRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                    )
            } else {
                materialFallback(content)
            }
            #else
            materialFallback(content)
            #endif
        } else {
            content
                .background(Color(red: 0.13, green: 0.13, blue: 0.16), in: .rect(cornerRadius: cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
        }
    }

    private func materialFallback(_ content: Content) -> some View {
        content
            .background(Color(red: 0.10, green: 0.10, blue: 0.13).opacity(0.72), in: .rect(cornerRadius: cornerRadius))
            .background(.ultraThinMaterial, in: .rect(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            )
    }
}

extension View {
    /// Gives a floating control or card a dark Liquid Glass surface (macOS 26) or dark material,
    /// or a clean dark card surface when Liquid Glass is toggled off.
    func floatingSurface(enabled: Bool = true, cornerRadius: CGFloat = Radius.medium) -> some View {
        modifier(FloatingSurface(enabled: enabled, cornerRadius: cornerRadius))
    }
}

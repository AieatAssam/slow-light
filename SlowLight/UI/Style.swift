import SwiftUI

extension Color {
    /// Marks what is switched on, and nothing else.
    static let active = Color(red: 1, green: 0.74, blue: 0.3)
}

enum Layout {
    /// On an iPad, wider lines and buttons would be harder to read and to reach.
    static let widest = 560.0
}

struct Dimmed: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        environment.colorSchemeContrast == .increased ? .white : .white.opacity(0.8)
    }
}

struct Shade: ShapeStyle {
    let opacity: Double

    func resolve(in environment: EnvironmentValues) -> Color {
        if environment.accessibilityReduceTransparency { return .black }
        return .black.opacity(environment.colorSchemeContrast == .increased ? max(opacity, 0.85) : opacity)
    }
}

extension View {
    /// Hides the last picture behind a message.
    func cover() -> some View {
        multilineTextAlignment(.center)
            .padding(32)
            .frame(maxWidth: Layout.widest)
            .frame(maxWidth: .infinity)
            .scrollsWhenTall()
            .background(.black)
    }

    func scrollsWhenTall() -> some View {
        GeometryReader { space in
            ScrollView { self.frame(minHeight: space.size.height) }
                .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// As tall as it needs to be where there is room, and scrolls where there is not.
    func fitsOrScrolls() -> some View { FittingScroll { self } }

    func caption() -> some View {
        font(.subheadline.weight(.medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Shade(opacity: 0.65), in: .rect(cornerRadius: 18))
            .frame(maxWidth: Layout.widest)
            .padding(.horizontal, 16)
    }
}

private struct FittingScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var fullHeight = CGFloat.infinity

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: fullHeight)
    }
}

struct MainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.black)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(minHeight: 50)
            .background(.white.opacity(configuration.isPressed ? 0.7 : 1), in: .capsule)
    }
}

struct PlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white.opacity(configuration.isPressed ? 0.6 : 1))
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(.rect)
    }
}

/// Leaves a disabled button's look to its label. The plain style would dim it until it cannot be read.
struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct SettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open Settings") {
            if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
        }
    }
}

extension Double {
    /// "2.5", or "0.25" when a tenth would hide too much.
    var seconds: String { formatted(.number.precision(.fractionLength(0...2))) }

    var inSeconds: String { "\(seconds) \((self * 100).rounded() == 100 ? "second" : "seconds")" }
}

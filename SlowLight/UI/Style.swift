import SwiftUI

extension Color {
    /// The colour of the pulse. Marks what is switched on, and nothing else.
    static let active = Color(red: 1, green: 0.74, blue: 0.3)
}

extension View {
    /// Hides the last picture behind a message. Scrolls when the text is large.
    func cover() -> some View {
        multilineTextAlignment(.center)
            .padding(32)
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

    /// Keeps text readable over any picture.
    func caption() -> some View {
        font(.subheadline.weight(.medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.65), in: .rect(cornerRadius: 18))
            .padding(.horizontal, 16)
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
}

import SwiftUI

/// Takes the place of the controls until the clip has gone somewhere.
struct UnsavedClipPanel: View {
    let clip: URL
    let reason: UnsavedReason
    let delete: () -> Void
    @State private var wordsHeight = CGFloat.infinity

    var body: some View {
        VStack(spacing: 16) {
            ScrollView {
                words.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { wordsHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: wordsHeight)
            buttons
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: .infinity)
    }

    private var words: some View {
        VStack(spacing: 8) {
            Text("Your clip is not in Photos yet").font(.headline).accessibilityAddTraits(.isHeader)
            Text(explanation).font(.subheadline).foregroundStyle(Dimmed())
        }
        .frame(maxWidth: .infinity)
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            ShareLink(item: clip) { Text("Share the clip").frame(maxWidth: .infinity) }
                .buttonStyle(MainButtonStyle())
            if reason == .photosDenied { SettingsButton().buttonStyle(PlainButtonStyle()) }
            Button("Delete the clip", role: .destructive, action: delete).buttonStyle(PlainButtonStyle())
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var explanation: String {
        switch reason {
        case .photosDenied: "Allow Slow Light to add to Photos in Settings, or share the clip somewhere else."
        case .photosFailed: "Photos could not save it. Share it somewhere else."
        }
    }
}

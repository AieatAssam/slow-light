import SwiftUI

/// Takes the place of the controls until the clip has gone somewhere.
struct UnsavedClipPanel: View {
    let clip: URL
    let reason: UnsavedReason
    let delete: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(maxWidth: .infinity)
    }

    private var content: some View {
        VStack(spacing: 8) {
            Text("Your clip is not in Photos yet").font(.headline)
            Text(explanation)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
                .padding(.bottom, 8)
            ShareLink(item: clip) { Text("Share the clip").frame(maxWidth: .infinity) }
                .buttonStyle(MainButtonStyle())
            if reason == .photosDenied { SettingsButton().buttonStyle(PlainButtonStyle()) }
            Button("Delete the clip", role: .destructive, action: delete).buttonStyle(PlainButtonStyle())
        }
        .multilineTextAlignment(.center)
        .padding(20)
    }

    private var explanation: String {
        switch reason {
        case .photosDenied: "Allow Slow Light to add to Photos in Settings, or share the clip somewhere else."
        case .photosFailed: "Photos could not save it. Share it somewhere else."
        }
    }
}

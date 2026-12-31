import SwiftUI

struct UnsavedClipPanel: View {
    let clip: URL
    let reason: UnsavedReason
    let othersWaiting: Int
    let retry: () -> Void
    let keep: () -> Void
    let delete: () -> Void
    @State private var fullHeight = CGFloat.infinity

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                words
                buttons
            }
            .multilineTextAlignment(.center)
            .padding(20)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: fullHeight)
    }

    private var words: some View {
        VStack(spacing: 8) {
            Text("Your clip is not in Photos yet").font(.headline).accessibilityAddTraits(.isHeader)
            Text(explanation + others).font(.subheadline).foregroundStyle(Dimmed())
        }
        .frame(maxWidth: .infinity)
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            switch reason {
            case .photosDenied:
                share.buttonStyle(MainButtonStyle())
                SettingsButton().buttonStyle(PlainButtonStyle())
            case .photosFailed:
                Button(action: retry) { Text("Try again").frame(maxWidth: .infinity) }.buttonStyle(MainButtonStyle())
                share.buttonStyle(PlainButtonStyle())
            }
            Button("Keep it for later", action: keep).buttonStyle(PlainButtonStyle())
            Button("Delete the clip", role: .destructive, action: delete).buttonStyle(PlainButtonStyle())
        }
    }

    private var share: some View { ShareLink(item: clip) { Text("Share the clip").frame(maxWidth: .infinity) } }

    /// Without it, the next clip's panel would look as if the button had done nothing.
    private var others: String {
        switch othersWaiting {
        case 0: ""
        case 1: " 1 other clip is waiting too."
        default: " \(othersWaiting) other clips are waiting too."
        }
    }

    private var explanation: String {
        switch reason {
        case .photosDenied: "Allow Slow Light to add to Photos in Settings, or share the clip somewhere else."
        case .photosFailed: "Photos could not save it. Try again, or share it somewhere else."
        }
    }
}

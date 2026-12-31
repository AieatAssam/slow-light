import SwiftUI

/// For a clip or a photo.
struct UnsavedPanel: View {
    /// "clip" or "photo".
    let kind: String
    let file: URL
    let reason: UnsavedReason
    let othersWaiting: Int
    let retry: () -> Void
    let keep: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            words
            buttons
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: .infinity)
        .fitsOrScrolls()
    }

    private var words: some View {
        VStack(spacing: 8) {
            Text("Your \(kind) is not in Photos yet").font(.headline).accessibilityAddTraits(.isHeader)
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
            Button("Delete the \(kind)", role: .destructive, action: delete).buttonStyle(PlainButtonStyle())
        }
    }

    private var share: some View { ShareLink(item: file) { Text("Share the \(kind)").frame(maxWidth: .infinity) } }

    /// Without it, the next one's panel would look as if the button had done nothing.
    private var others: String {
        switch othersWaiting {
        case 0: ""
        case 1: " 1 other \(kind) is waiting too."
        default: " \(othersWaiting) other \(kind)s are waiting too."
        }
    }

    private var explanation: String {
        switch reason {
        case .photosDenied: "Allow Slow Light to add to Photos in Settings, or share the \(kind) somewhere else."
        case .photosFailed: "Photos could not save it. Try again, or share it somewhere else."
        }
    }
}

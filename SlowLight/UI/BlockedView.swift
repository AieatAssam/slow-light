import SwiftUI

struct BlockedView: View {
    let reason: BlockReason
    let retry: () -> Void
    let startDemo: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(explanation).foregroundStyle(Dimmed())
            if case .failed = reason {
                Button("Try again", action: retry).buttonStyle(MainButtonStyle()).padding(.top, 12)
                Button("Try the demo", action: startDemo).buttonStyle(PlainButtonStyle())
            } else {
                Button("Try the demo", action: startDemo).buttonStyle(MainButtonStyle()).padding(.top, 12)
            }
            if reason == .cameraDenied { SettingsButton().buttonStyle(PlainButtonStyle()) }
        }
        .cover()
    }

    private var title: String {
        switch reason {
        case .unsupported: "This \(Device.name) has no depth camera"
        case .cameraDenied: "Slow Light needs the camera"
        case .failed: "The camera stopped"
        }
    }

    private var explanation: String {
        switch reason {
        case .unsupported:
            "Slow Light measures how far away things are with the LiDAR scanner on iPhone Pro and iPad Pro models. The demo shows the same effect in a drawn room."
        case .cameraDenied:
            "Allow the camera in Settings, or look at the demo. Nothing leaves your \(Device.name)."
        case .failed(let reason):
            reason
        }
    }
}

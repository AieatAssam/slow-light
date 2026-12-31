import SwiftUI

struct BlockedView: View {
    let reason: BlockReason
    let startDemo: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 20) {
            Text(title).font(.title2.bold())
            Text(explanation)
            Button("Try the demo", action: startDemo)
                .buttonStyle(.borderedProminent)
            if reason == .cameraDenied {
                Button("Open Settings") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
            }
        }
        .cover()
    }

    private var title: String {
        switch reason {
        case .unsupported: "This iPhone has no depth camera"
        case .cameraDenied: "Slow Light needs the camera"
        case .failed: "The camera stopped"
        }
    }

    private var explanation: String {
        switch reason {
        case .unsupported:
            "Slow Light measures how far away things are with the LiDAR scanner on iPhone Pro models. The demo shows the same effect in a drawn room."
        case .cameraDenied:
            "Allow the camera in Settings, or look at the demo. Nothing leaves your iPhone."
        case .failed(let reason):
            reason
        }
    }
}

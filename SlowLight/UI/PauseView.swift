import SwiftUI

struct PauseView: View {
    let reason: PauseReason

    var body: some View {
        VStack(spacing: 12) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(explanation).foregroundStyle(Dimmed())
        }
        .cover()
    }

    private var title: String {
        switch reason {
        case .thermal: "Paused to let your \(Device.word) cool down"
        case .interrupted, .background: "Paused"
        }
    }

    private var explanation: String {
        switch reason {
        case .thermal: "Your \(Device.name) is too hot to keep up. The picture comes back by itself."
        case .interrupted, .background: "Something else is using the camera."
        }
    }
}

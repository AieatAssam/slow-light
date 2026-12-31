import SwiftUI

struct RootView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LiveView(attach: model.attach).ignoresSafeArea()
            switch model.screen {
            case .launching, .paused(.background), .running:
                EmptyView()
            case .blocked(let reason):
                BlockedView(reason: reason) { model.send(.choseDemo) }
            case .paused(.interrupted):
                Text("Paused while something else is using the camera.").cover()
            case .filling(let remaining):
                Countdown(remaining: remaining)
            }
        }
        .foregroundStyle(.white)
        .statusBarHidden()
        .onAppear { model.launch() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.enterForeground()
            case .background: model.send(.enteredBackground)
            default: break
            }
        }
    }
}

private struct Countdown: View {
    let remaining: Double

    var body: some View {
        Text("Light from 5 m arrives in \(remaining, format: .number.precision(.fractionLength(1))) s")
            .monospacedDigit()
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.black.opacity(0.6), in: .capsule)
            .accessibilityIdentifier("countdown")
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 32)
    }
}

extension View {
    /// Hides the last picture behind a message.
    func cover() -> some View {
        multilineTextAlignment(.center)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
    }
}

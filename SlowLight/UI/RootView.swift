import SwiftUI

struct RootView: View {
    let model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            LiveView(attach: model.attach).ignoresSafeArea()
            if model.remaining > 0 {
                Text("Light from 5 m arrives in \(model.remaining, format: .number.precision(.fractionLength(1))) s")
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.6), in: .capsule)
                    .padding(.bottom, 32)
                    .accessibilityIdentifier("countdown")
            }
        }
        .background(.black)
        .statusBarHidden()
        .task { model.start() }
    }
}

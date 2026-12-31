import SwiftUI

/// Large enough to be read from a few steps behind the phone. Whoever is in the picture faces its back and cannot see it.
struct CountdownNumber: View {
    let seconds: Int
    @ScaledMetric(relativeTo: .largeTitle) private var size = 170

    var body: some View {
        Text("\(seconds)")
            .font(.system(size: size, weight: .bold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .padding(.horizontal, 32)
            .background(Shade(opacity: 0.65), in: .rect(cornerRadius: 40))
            .padding(24)
            .accessibilityLabel("Self-timer")
            .accessibilityValue("\(seconds)")
            .accessibilityIdentifier("timer")
    }
}

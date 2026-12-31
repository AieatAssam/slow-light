import SwiftUI

struct SpeedSlider: View {
    @Binding var speed: SpeedOfLight
    let isDragging: (Bool) -> Void
    /// Where the finger holds the thumb. Rounding it to the speed's own place meanwhile would push the thumb away.
    @State private var held: Double?

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("Speed of light").foregroundStyle(Dimmed())
                Spacer()
                Text(speed.label).fontWeight(.semibold).monospacedDigit().fixedSize()
            }
            .font(.subheadline)
            .accessibilityHidden(true)
            Slider(value: position, in: 0...1) { editing in
                held = editing ? SpeedScale.position(of: speed) : nil
                isDragging(editing)
            }
                .tint(.white)
                .frame(minHeight: 44)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed of light")
        .accessibilityValue(speed.spoken)
        .accessibilityIdentifier("speed")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: speed = SpeedScale.step(from: speed, up: true)
            case .decrement: speed = SpeedScale.step(from: speed, up: false)
            @unknown default: break
            }
        }
    }

    private var position: Binding<Double> {
        Binding { held ?? SpeedScale.position(of: speed) } set: {
            if held != nil { held = $0 }
            speed = SpeedScale.speed(at: $0)
        }
    }
}

extension SpeedOfLight {
    var label: String {
        switch self {
        case .finite(let c): "\(c.formatted(.number.precision(.fractionLength(c < 9.95 ? 1 : 0)))) m/s"
        case .real: "Real"
        }
    }

    var spoken: String {
        switch self {
        case .finite(let c):
            switch (c * 10).rounded() / 10 {
            case 1: "1 metre per second"
            case let shown: "\(shown.formatted(.number.precision(.fractionLength(0...1)))) metres per second"
            }
        case .real: "Real, no delay"
        }
    }
}

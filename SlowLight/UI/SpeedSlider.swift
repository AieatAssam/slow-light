import SwiftUI

struct SpeedSlider: View {
    @Binding var speed: SpeedOfLight
    let isDragging: (Bool) -> Void
    @Environment(\.scenePhase) private var scenePhase
    /// Where the finger holds the thumb, nil without one. Rounding it to the speed's own place meanwhile would push the thumb away.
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
                hold(editing && scenePhase == .active ? SpeedScale.position(of: speed) : nil)
            }
                .tint(.white)
                .frame(minHeight: 44)
        }
        // SwiftUI cuts such a drag short by writing the end of the scale, sometimes twice, and may never say that it is over.
        .onChange(of: scenePhase) { if scenePhase != .active { hold(nil) } }
        .onDisappear { hold(nil) }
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

    private func hold(_ position: Double?) {
        held = position
        isDragging(position != nil)
    }

    private var position: Binding<Double> {
        Binding { held ?? SpeedScale.position(of: speed) } set: {
            guard held != nil else { return }
            held = $0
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

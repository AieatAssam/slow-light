import SwiftUI

/// The key to the delay map, up to the delay of light from the furthest depth.
struct DelayLegend: View {
    let speed: SpeedOfLight

    private static let ramp = (0...16).map { step in
        let c = delayColour(Float(step) / 16)
        return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
    }

    var body: some View {
        Group {
            if speed == .real {
                Text("No delay. All of this is now.")
            } else {
                VStack(spacing: 6) {
                    LinearGradient(colors: Self.ramp, startPoint: .leading, endPoint: .trailing)
                        .frame(height: 10)
                        .clipShape(.capsule)
                    ViewThatFits(in: .horizontal) {
                        scale([0, speed.fillTime / 2, speed.fillTime])
                        scale([0, speed.fillTime])
                    }
                    .monospacedDigit()
                }
            }
        }
        .caption()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Delay map key")
        .accessibilityValue(
            speed == .real ? "No delay" : "Yellow is no delay, blue is \(speed.fillTime.inSeconds) late")
        .accessibilityIdentifier("legend")
    }

    private func scale(_ marks: [Double]) -> some View {
        HStack {
            ForEach(marks, id: \.self) { mark in
                if mark > 0 { Spacer() }
                Text("\(mark.seconds) s").fixedSize()
            }
        }
    }
}

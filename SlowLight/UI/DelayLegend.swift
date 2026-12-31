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
                    HStack {
                        Text("0 s")
                        Spacer()
                        Text("\((speed.fillTime / 2).seconds) s")
                        Spacer()
                        Text("\(speed.fillTime.seconds) s")
                    }
                    .monospacedDigit()
                }
            }
        }
        .caption()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Delay map key")
        .accessibilityValue(
            speed == .real ? "No delay" : "Yellow is no delay, blue is \(speed.fillTime.seconds) seconds late")
        .accessibilityIdentifier("legend")
    }
}

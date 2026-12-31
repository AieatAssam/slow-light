import SwiftUI

/// Lies over the live view, so the picture fills behind it.
struct FirstRunCard: View {
    let start: () -> Void
    let startDemo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text("Prop up your \(Device.word).")
                Text("Stand 4 metres away.")
                Text("Wave.")
            }
            .font(.largeTitle.bold())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Prop up your \(Device.word). Stand 4 metres away. Wave.")
            .accessibilityAddTraits(.isHeader)
            Text("You will see it two seconds later.")
                .font(.title3)
                .foregroundStyle(Dimmed())
                .padding(.top, 16)
            Spacer(minLength: 32)
            VStack(spacing: 8) {
                Button(action: start) { Text("Start").frame(maxWidth: .infinity) }
                    .buttonStyle(MainButtonStyle())
                Button("Try the demo", action: startDemo)
                    .buttonStyle(PlainButtonStyle())
            }
            .frame(maxWidth: .infinity)
        }
        .padding(24)
        .frame(maxWidth: Layout.widest)
        .frame(maxWidth: .infinity)
        .scrollsWhenTall()
        .background(Shade(opacity: 0.7))
    }
}

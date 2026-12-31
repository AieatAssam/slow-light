import SwiftUI

/// Takes the place of the buttons, so that the picture stays in view while its look is chosen.
struct EffectsPanel: View {
    @Bindable var model: AppModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Effects").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done", action: close).buttonStyle(PlainButtonStyle())
            }
            VStack(alignment: .leading, spacing: 14) {
                row("Delay map", "Yellow is now and blue is late.", isOn: $model.delayMap)
                if model.speed == .real {
                    Text("The next three need a slower speed of light.").font(.subheadline)
                }
                ForEach(LightEffects.choices, id: \.title) { choice in
                    row(choice.title, choice.lookFor, isOn: isOn(choice.effect))
                        .disabled(model.speed == .real)
                }
            }
            .padding(.bottom, 8)
            // A switch is drawn a little wider than it says, and scrolling clips it.
            .padding(.trailing, 4)
            .fitsOrScrolls()
        }
    }

    private func row(_ title: String, _ lookFor: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(lookFor).font(.footnote).foregroundStyle(Dimmed())
            }
        }
        .tint(.active)
        .accessibilityIdentifier(title)
    }

    private func isOn(_ effect: LightEffects) -> Binding<Bool> {
        Binding { model.effects.contains(effect) } set: { on in
            if on { model.effects.insert(effect) } else { model.effects.remove(effect) }
        }
    }
}

extension LightEffects {
    static let choices: [(effect: LightEffects, title: String, lookFor: String)] = [
        (.redShift, "Red shift", "Things redden as they move away and turn blue as they come closer."),
        (.headlight, "Headlight", "Things get brighter as they come closer and darker as they move away."),
        (.splitColours, "Split colours", "Red light outruns blue. Look for coloured edges on what moves."),
    ]
}

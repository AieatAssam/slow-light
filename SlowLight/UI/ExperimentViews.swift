import SwiftUI

/// The list, in the place of the buttons.
struct ExperimentsPanel: View {
    let words: (Experiment) -> String
    let choose: (Experiment) -> Void
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Things to try").font(.headline).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done", action: close).buttonStyle(PlainButtonStyle())
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Experiment.all) { experiment in
                    Button { choose(experiment) } label: { row(experiment) }
                        .buttonStyle(BarButtonStyle())
                        .accessibilityLabel(experiment.title)
                        .accessibilityValue(words(experiment))
                }
            }
            .fitsOrScrolls()
            // The picture keeps its share. Large text needs all there is.
            .frame(maxHeight: textSize.isAccessibilitySize ? nil : 290)
        }
    }

    private func row(_ experiment: Experiment) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if !textSize.isAccessibilitySize { Image(systemName: experiment.symbol).font(.title3).frame(width: 30) }
            VStack(alignment: .leading, spacing: 2) {
                Text(experiment.title).font(.subheadline.weight(.semibold))
                Text(words(experiment)).font(.footnote).foregroundStyle(Dimmed())
            }
            .multilineTextAlignment(.leading)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }
}

/// Stays over the picture until it is dismissed.
struct ExperimentCard: View {
    let words: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(words)
                .font(.subheadline.weight(.medium))
                .accessibilityIdentifier("experiment")
                .frame(maxWidth: .infinity, alignment: .leading)
                .fitsOrScrolls()
                .padding(.vertical, 12)
            Button(action: close) {
                Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(BarButtonStyle())
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityLabel("Close the instruction")
        }
        .padding(.leading, 14)
        .background(Shade(opacity: 0.65), in: .rect(cornerRadius: 18))
        .padding(.horizontal, 16)
    }
}

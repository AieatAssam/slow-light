import SwiftUI

/// Over the picture, above the buttons, as in the phone's own camera app.
struct CameraPicker: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(model.cameras, id: \.self) { camera in
                let isChosen = model.state.camera == camera
                Button { model.turn(to: camera) } label: {
                    Text(camera.shortName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(isChosen ? Color.active : .white)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(BarButtonStyle())
                .accessibilityLabel(camera.name)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Text(camera.shortName) }
            }
        }
        .padding(.horizontal, 6)
        .background(Shade(opacity: 0.65), in: .capsule)
        .opacity(model.canChangeCamera ? 1 : 0.6)
        .disabled(!model.canChangeCamera)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

extension CameraChoice {
    var shortName: String {
        switch self {
        case .back: "1×"
        case .backClose: "2×"
        case .front: "Front"
        }
    }

    var name: String {
        switch self {
        case .back: "Back camera"
        case .backClose: "Back camera, twice as close"
        case .front: "Front camera"
        }
    }
}

import SwiftUI

struct ControlsView: View {
    @Bindable var model: AppModel
    let isDragging: (Bool) -> Void

    var body: some View {
        VStack(spacing: 14) {
            SpeedSlider(speed: $model.speed, isDragging: isDragging)
            HStack(spacing: 4) {
                pulse.padding(.trailing, 8)
                delay
                record
                source
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var pulse: some View {
        let isOff = model.speed == .real
        return Button(action: model.firePulse) {
            ViewThatFits(in: .horizontal) {
                Label("Pulse", systemImage: "dot.radiowaves.left.and.right").padding(.horizontal, 16)
                Text("Pulse").minimumScaleFactor(0.7).padding(.horizontal, 12)
            }
            .font(.headline)
            .lineLimit(1)
            .foregroundStyle(isOff ? .white.opacity(0.5) : .black)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                isOff ? .white.opacity(0.12) : model.readout.pulseReach != nil ? Color.active : .white, in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(isOff)
        .accessibilityLabel("Pulse")
        .accessibilityValue(model.readout.pulseReach != nil ? "Crossing the room" : "Ready")
        .accessibilityHint(
            isOff ? "Needs a slower speed of light" : "Sends a flash of light from the phone and shows it cross the room")
        .accessibilityShowsLargeContentViewer { Label("Pulse", systemImage: "dot.radiowaves.left.and.right") }
    }

    private var delay: some View {
        BarButton(title: "Delay map", symbol: "circle.lefthalf.filled", isActive: model.delayMap) {
            model.delayMap.toggle()
        }
        .accessibilityValue(model.delayMap ? "On" : "Off")
        .accessibilityHint("Colours the picture by how late each part is")
    }

    @ViewBuilder private var record: some View {
        switch model.recording {
        case .recording(let since):
            TimelineView(.periodic(from: since, by: 1)) { time in
                let elapsed = Duration.seconds(max(0, time.date.timeIntervalSince(since)).rounded())
                BarButton(
                    title: elapsed.formatted(.time(pattern: .minuteSecond)), symbol: "stop.circle.fill", isActive: true
                ) { model.send(.toggle) }
                .accessibilityLabel("Stop recording")
                .accessibilityValue(elapsed.formatted(.units(allowed: [.minutes, .seconds], width: .wide)))
            }
        case .starting:
            BarButton(title: "Record", symbol: "record.circle", isActive: false) { model.send(.toggle) }
        case .cancelling, .finishing, .saving:
            BarButton(title: "Saving", symbol: "record.circle", isActive: false) {}
                .disabled(true)
        case .idle, .saved, .failed, .unsaved:
            BarButton(title: "Record", symbol: "record.circle", isActive: false) { model.send(.toggle) }
                .accessibilityHint("Records a silent video and saves it to Photos")
        }
    }

    @ViewBuilder private var source: some View {
        if model.state.stage == .live(.demo) {
            if model.hasDepthCamera {
                BarButton(title: "Camera", symbol: "camera", isActive: false, action: model.chooseCamera)
            }
        } else {
            BarButton(title: "Demo", symbol: "cube", isActive: false) { model.send(.choseDemo) }
                .accessibilityHint("Shows a drawn room instead of the camera")
        }
    }
}

private struct BarButton: View {
    let title: String
    let symbol: String
    let isActive: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3).frame(height: 26)
                Text(title).font(.caption2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(isActive ? Color.active : .white)
            .opacity(isEnabled ? 1 : 0.5)
            .frame(minWidth: 60, minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }
}

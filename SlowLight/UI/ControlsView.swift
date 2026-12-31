import SwiftUI

/// What stands in the place of the buttons.
enum ControlPanel { case effects, experiments }

struct ControlsView: View {
    @Bindable var model: AppModel
    @Binding var panel: ControlPanel?
    let isDragging: (Bool) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 14) {
            SpeedSlider(speed: $model.speed, isDragging: isDragging)
            switch panel {
            case .effects: EffectsPanel(model: model) { panel = nil }
            case .experiments:
                ExperimentsPanel(words: model.words) {
                    model.choose($0)
                    panel = nil
                } close: {
                    panel = nil
                }
            case nil: buttons
            }
        }
        .frame(maxWidth: Layout.widest)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private var buttons: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                pulse.padding(.trailing, 8)
                Group {
                    photo
                    record
                    freeze
                }
                .frame(width: 64)
            }
            HStack(spacing: 4) {
                effects
                experiments
                timer
                source
            }
        }
        // Four buttons in a row cannot grow further. Holding one shows its name large.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var pulse: some View {
        let isOff = !model.canPulse
        return Button { model.firePulse() } label: {
            HStack {
                if !textSize.isAccessibilitySize { Image(systemName: "dot.radiowaves.left.and.right") }
                Text("Pulse").fixedSize()
            }
            .font(.headline)
            .foregroundStyle(isOff ? .white.opacity(0.75) : .black)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                isOff ? .white.opacity(0.1) : model.readout.isPulsing ? Color.active : .white, in: .capsule)
        }
        .buttonStyle(BarButtonStyle())
        .disabled(isOff)
        .accessibilityLabel("Pulse")
        .accessibilityValue(model.readout.isPulsing ? "Crossing the room" : "Ready")
        .accessibilityHint(
            model.isFrozen ? "Not while the picture is frozen"
                : isOff ? "Needs a slower speed of light" : "Sends a flash of light from the \(Device.word) and shows it cross the room")
        .accessibilityShowsLargeContentViewer { Label("Pulse", systemImage: "dot.radiowaves.left.and.right") }
    }

    @ViewBuilder private var photo: some View {
        if isCountingDown(to: .photo) {
            cancel(action: model.pressPhoto)
        } else {
            BarButton(title: "Photo", symbol: "camera.aperture", isActive: false, action: model.pressPhoto)
                .disabled(model.photos.state == .taking || model.timer.countdown != nil)
                .accessibilityHint("Saves the picture to Photos")
        }
    }

    private func isCountingDown(to shot: Shot) -> Bool { model.timer.countdown?.shot == shot }

    private func cancel(action: @escaping () -> Void) -> some View {
        BarButton(title: "Cancel", symbol: "xmark.circle", isActive: true, action: action)
            .accessibilityHint("Stops the self-timer")
    }

    private var timer: some View {
        let timer = model.timer
        let words = timer.length == .off ? "Timer" : "\(timer.length.rawValue) s"
        return BarButton(title: words, symbol: "timer", isActive: timer.length != .off) { timer.length = timer.length.next }
            .disabled(timer.countdown != nil)
            .accessibilityLabel("Self-timer")
            .accessibilityValue(timer.length == .off ? "Off" : "\(timer.length.rawValue) seconds")
            .accessibilityHint("Waits before a photo or a recording")
    }

    private var freeze: some View {
        BarButton(
            title: model.isFrozen ? "Unfreeze" : "Freeze", symbol: model.isFrozen ? "play.fill" : "snowflake",
            isActive: model.isFrozen, action: model.toggleFreeze
        )
        .disabled(!model.canFreeze)
        .accessibilityHint(model.isFrozen ? "Goes back to the live picture" : "Holds this moment, to look at it at other speeds")
    }

    private var effects: some View {
        let on = (model.delayMap ? ["Delay map"] : [])
            + LightEffects.choices.filter { model.effects.contains($0.effect) }.map(\.title)
        return BarButton(title: "Effects", symbol: "wand.and.stars", isActive: !on.isEmpty) { panel = .effects }
            .accessibilityValue(on.isEmpty ? "None on" : on.formatted())
            // A panel would hide the button that cancels.
            .disabled(model.timer.countdown != nil)
            .accessibilityHint("Shows what slow light does to colours and brightness")
    }

    private var experiments: some View {
        BarButton(title: "Try this", symbol: "lightbulb", isActive: false) { panel = .experiments }
            .disabled(model.timer.countdown != nil)
            .accessibilityHint("Lists experiments with slow light")
    }

    @ViewBuilder private var record: some View {
        switch model.recording {
        case _ where isCountingDown(to: .recording): cancel(action: model.pressRecord)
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
            BarButton(title: "Record", symbol: "record.circle", isActive: false, action: model.pressRecord)
                .disabled(model.isFrozen || model.timer.countdown != nil)
                .accessibilityHint(
                    model.isFrozen ? "Not while the picture is frozen" : "Records a silent video and saves it to Photos")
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
                Text(title).font(.caption2.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(isActive ? Color.active : .white)
            .opacity(isEnabled ? 1 : 0.6)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(BarButtonStyle())
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }
}

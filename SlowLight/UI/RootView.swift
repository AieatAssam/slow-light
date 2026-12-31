import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @State private var controlsShown = true
    @State private var dragging = false
    @State private var touches = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LiveView(attach: model.attach)
                .ignoresSafeArea()
                .onTapGesture { touches += 1 }
                .accessibilityElement()
                .accessibilityLabel(pictureLabel)
                .accessibilityHidden(!showsPicture)
                .accessibilityIdentifier("picture")
            VStack(spacing: 0) {
                message.frame(maxWidth: .infinity, maxHeight: .infinity)
                if case .unsaved(let clip, let reason) = model.recording {
                    UnsavedClipPanel(clip: clip, reason: reason) { model.send(RecordingEvent.dismissed) }
                        .background { barBackground }
                } else if showsPicture, controlsShown {
                    controls.transition(.opacity)
                }
            }
        }
        .foregroundStyle(.white)
        .statusBarHidden()
        .persistentSystemOverlays(controlsShown ? .automatic : .hidden)
        .onAppear {
            model.reduceMotion = reduceMotion
            model.launch()
        }
        .onChange(of: reduceMotion) { model.reduceMotion = reduceMotion }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.enterForeground()
            case .background: model.send(.enteredBackground)
            default: break
            }
        }
        .task(id: Hold(isHeld: controlsHeld, touches: touches)) {
            withAnimation(.easeOut(duration: 0.15)) { controlsShown = true }
            guard !controlsHeld, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            withAnimation(.easeIn(duration: 0.4)) { controlsShown = false }
        }
        .task(id: model.recording) {
            switch model.recording {
            case .saved: announce("Saved to Photos")
            case .failed(let reason): announce(reason)
            default: return
            }
            if (try? await Task.sleep(for: .seconds(3))) != nil { model.send(RecordingEvent.dismissed) }
        }
        .onChange(of: isFilling) { _, filling in
            if filling {
                announce("Waiting for light from 5 metres")
            } else if model.screen == .running {
                announce("Light from 5 metres has arrived")
            }
        }
    }

    private struct Hold: Equatable {
        let isHeld: Bool
        let touches: Int
    }

    private var controlsHeld: Bool {
        model.controlsPinned || voiceOver || switchControl || dragging || model.recording != .idle || !showsPicture
    }

    private var showsPicture: Bool {
        switch model.screen {
        case .filling, .running: true
        default: false
        }
    }

    private var isFilling: Bool {
        if case .filling = model.screen { true } else { false }
    }

    private var pictureLabel: String {
        let place = model.state.stage == .live(.demo) ? "Drawn room" : "Live view"
        return model.speed == .real
            ? "\(place). Everything appears at once."
            : "\(place). Things 5 metres away appear \(model.speed.fillTime.seconds) seconds late."
    }

    @ViewBuilder private var message: some View {
        switch model.screen {
        case .launching, .paused(.background): Color.black.ignoresSafeArea()
        case .blocked(let reason): BlockedView(reason: reason) { model.send(.choseDemo) }
        case .paused(let reason): PauseView(reason: reason)
        case .firstRun:
            FirstRunCard(start: { model.send(.dismissedFirstRun) }, startDemo: { model.send(.choseDemo) })
        case .filling, .running:
            VStack(spacing: 10) {
                if model.state.stage == .live(.demo), controlsShown { demoCaption }
                Spacer()
                notice
                if model.delayMap { DelayLegend(speed: model.speed) }
            }
            .padding(.vertical, 12)
            .allowsHitTesting(false)
        }
    }

    private var demoCaption: some View {
        Text(model.speed == .real
            ? "Demo room, shown as it is now."
            : "Demo room. The wave is 4 metres away, so you see it \(delay(of: 4)) seconds late.")
            .caption()
    }

    private func delay(of distance: Double) -> String {
        (distance * model.speed.fillTime / MarchPlan.dmax).formatted(.number.precision(.fractionLength(0...1)))
    }

    @ViewBuilder private var notice: some View {
        switch model.recording {
        case .saved: Text("Saved to Photos").caption()
        case .failed(let reason): Text(reason).caption()
        default:
            if model.readout.notice == .holdSteady {
                Text("Hold steady while your iPhone finds its place").caption()
            } else if case .filling(let remaining) = model.screen {
                Text("Light from 5 m arrives in \(remaining, format: .number.precision(.fractionLength(1))) s")
                    .monospacedDigit()
                    .caption()
                    .accessibilityIdentifier("countdown")
            } else if model.readout.notice == .moveSlower {
                Text("Move more slowly for a fuller picture").caption()
            } else if let reach = model.readout.pulseReach {
                Text("The flash lights things \(reach, format: .number.precision(.fractionLength(1))) m away")
                    .monospacedDigit()
                    .caption()
                    .accessibilityHidden(true)
            }
        }
    }

    private var controls: some View {
        ControlsView(model: model) { dragging = $0 }
            .simultaneousGesture(TapGesture().onEnded { touches += 1 })
            .background { barBackground }
    }

    private var barBackground: some View {
        Rectangle().fill(.black.opacity(0.45)).background(.ultraThinMaterial).ignoresSafeArea()
    }

    private func announce(_ words: String) { AccessibilityNotification.Announcement(words).post() }
}

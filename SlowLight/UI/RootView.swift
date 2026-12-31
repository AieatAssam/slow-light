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
    @State private var flashes = 0
    @State private var panel: ControlPanel?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LiveView(attach: model.attach, onHold: flash)
                .ignoresSafeArea()
                .onTapGesture { touches += 1 }
                .accessibilityElement()
                .accessibilityLabel(pictureLabel)
                .accessibilityHidden(!showsPicture)
                .accessibilityIdentifier("picture")
            VStack(spacing: 0) {
                if let unsavedPanel {
                    // The words over the picture would leave too little room for large text.
                    if showsPicture { Spacer(minLength: 0) } else { fullMessage }
                    unsavedPanel
                        .background { barBackground }
                        // At the largest text there is room for one of the two. The message is back once the file is dealt with.
                        .layoutPriority(1)
                } else {
                    fullMessage
                    if showsPicture, controlsShown {
                        if panel == nil, !model.cameras.isEmpty {
                            CameraPicker(model: model)
                                .simultaneousGesture(TapGesture().onEnded { touches += 1 })
                                .padding(.bottom, 10)
                                .transition(.opacity)
                        }
                        controls.transition(.opacity)
                            // At the largest text half the screen shows one line of the list.
                            .layoutPriority(panel == .experiments ? 1 : 0)
                    }
                }
            }
        }
        .overlay {
            if !reduceMotion {
                Color.white.ignoresSafeArea().phaseAnimator([0, 0.8], trigger: model.photos.count) { white, opacity in
                    white.opacity(opacity)
                } animation: { $0 > 0 ? .linear(duration: 0.05) : .easeOut(duration: 0.35) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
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
        // The flash is seen only once its light has come back, up to seconds later.
        .sensoryFeedback(.impact, trigger: flashes)
        .sensoryFeedback(.impact, trigger: model.photos.count)
        .onChange(of: showsPicture) { panel = nil }
        .task(id: Hold(isHeld: controlsHeld, touches: touches)) {
            withAnimation(.easeOut(duration: 0.15)) { controlsShown = true }
            guard !controlsHeld, let wait = model.controlsFadeAfter, (try? await Task.sleep(for: wait)) != nil else { return }
            withAnimation(.easeIn(duration: 0.4)) { controlsShown = false }
        }
        .onChange(of: isFilling) { _, filling in
            if filling {
                model.announce("Waiting for light from 5 metres")
            } else if model.screen == .running {
                model.announce("Light from 5 metres has arrived")
            }
        }
    }

    private struct Hold: Equatable {
        let isHeld: Bool
        let touches: Int
    }

    private var controlsHeld: Bool {
        voiceOver || switchControl || dragging || model.recording != .idle || !showsPicture
            || panel != nil || model.timer.countdown != nil
    }

    private func flash(at place: CGPoint) {
        guard showsPicture, model.canPulse else { return }
        touches += 1
        flashes += 1
        model.firePulse(at: place)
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
            : "\(place). Things 5 metres away appear \(model.speed.fillTime.inSeconds) late."
    }

    /// One at a time, the clip first, and none during a countdown, because it takes the place of the button that cancels. A
    /// photo waits until a recording is over and its result has been read: the panel also takes the place of the button that
    /// stops it, and must not turn into the clip's panel under a finger.
    private var unsavedPanel: UnsavedPanel? {
        guard model.timer.countdown == nil else { return nil }
        if case .unsaved(let clip, let reason) = model.recording {
            return UnsavedPanel(
                kind: "clip", file: clip, reason: reason, othersWaiting: model.waitingClips.count,
                retry: { model.send(.retry) }, keep: { model.send(.keptForLater) },
                delete: { model.send(RecordingEvent.dismissed) })
        }
        guard model.recording == .idle, let photo = model.photos.unsaved.first else { return nil }
        return UnsavedPanel(
            kind: "photo", file: photo.file, reason: photo.reason, othersWaiting: model.photos.unsaved.count - 1,
            retry: model.photos.retry, keep: model.photos.keepForLater, delete: model.photos.delete)
    }

    private var fullMessage: some View { message.frame(maxWidth: .infinity, maxHeight: .infinity) }

    @ViewBuilder private var message: some View {
        switch model.screen {
        case .launching, .paused(.background): Color.black.ignoresSafeArea()
        case .blocked(let reason): BlockedView(reason: reason, retry: model.chooseCamera) { model.send(.choseDemo) }
        case .paused(let reason): PauseView(reason: reason)
        case .firstRun:
            FirstRunCard(start: { model.send(.dismissedFirstRun) }, startDemo: { model.send(.choseDemo) })
        case .filling, .running:
            VStack(spacing: 10) {
                if let experiment = model.experiment, panel == nil, model.timer.countdown == nil {
                    ExperimentCard(words: model.words(for: experiment), close: model.closeExperiment).layoutPriority(1)
                }
                if showsDemoCaption { demoCaption.layoutPriority(1).allowsHitTesting(false) }
                Spacer(minLength: 0)
                Group {
                    notice
                    if model.delayMap { DelayLegend(speed: model.speed) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
            }
            .padding(.vertical, 12)
            // With nothing to say the stack is as narrow as nothing, and so would the number be.
            .frame(maxWidth: .infinity)
            .overlay {
                if let countdown = model.timer.countdown { CountdownNumber(seconds: countdown.seconds).allowsHitTesting(false) }
            }
        }
    }

    /// One thing is explained at a time, and the rest of the room is for the picture.
    private var showsDemoCaption: Bool {
        model.state.stage == .live(.demo) && controlsShown && panel == nil && !model.delayMap && !model.isFrozen
            && model.timer.countdown == nil && model.experiment == nil
    }

    /// Left out where it does not fit, because half a sentence helps nobody.
    private var demoCaption: some View {
        ViewThatFits(in: .vertical) {
            Text(DemoCaption.text(speed: model.speed, isFilling: isFilling)).caption()
            Color.clear.frame(height: 0)
        }
    }

    @ViewBuilder private var notice: some View {
        switch model.recording {
        case .saved: Text("Saved to Photos").caption()
        case .failed(let reason): Text(reason).caption()
        default: photoNotice
        }
    }

    @ViewBuilder private var photoNotice: some View {
        switch model.photos.state {
        case .saved: Text("Saved to Photos").caption()
        case .kept: Text("Your photo is not in Photos yet").caption()
        case .failed(let reason): Text(reason).caption()
        case .idle, .taking:
            if model.isFrozen {
                Text(model.frozenWords).caption().accessibilityIdentifier("frozen")
            } else if model.readout.notice == .holdSteady {
                Text("Hold steady while your \(Device.name) finds its place").caption()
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
        ControlsView(model: model, panel: $panel) { dragging = $0 }
            .simultaneousGesture(TapGesture().onEnded { touches += 1 })
            .background { barBackground }
    }

    private var barBackground: some View {
        // Across the whole width of a phone, and a card on an iPad.
        Rectangle().fill(Shade(opacity: 0.6)).background(.ultraThinMaterial)
            .clipShape(.rect(topLeadingRadius: Device.isPad ? 18 : 0, topTrailingRadius: Device.isPad ? 18 : 0))
            .ignoresSafeArea()
    }
}

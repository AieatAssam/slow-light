import Testing
@testable import SlowLight

@Suite struct AppReducerTests {
    /// Runs events from launch and returns the last state with every effect in order.
    func play(_ events: AppEvent...) -> (state: AppState, effects: [AppEffect]) {
        var state = AppState()
        let effects = events.flatMap { reduce(&state, $0) }
        return (state, effects)
    }

    @Test func launchFollowsWhatThePhoneCanDo() {
        let none = play(.launched(hasDepthCamera: false, .granted))
        #expect(none.state.stage == .blocked(.unsupported) && none.effects.isEmpty)
        let undecided = play(.launched(hasDepthCamera: true, .undecided))
        #expect(undecided.state.stage == .askingCamera && undecided.effects == [.askCamera])
        let granted = play(.launched(hasDepthCamera: true, .granted))
        #expect(granted.state.stage == .live(.camera) && granted.effects == [.run(.camera)])
        let denied = play(.launched(hasDepthCamera: true, .denied))
        #expect(denied.state.stage == .blocked(.cameraDenied) && denied.effects.isEmpty)
    }

    @Test func theAnswerToTheCameraQuestionDecides() {
        let yes = play(.launched(hasDepthCamera: true, .undecided), .cameraAnswered(granted: true))
        #expect(yes.state.stage == .live(.camera) && yes.effects == [.askCamera, .run(.camera)])
        let no = play(.launched(hasDepthCamera: true, .undecided), .cameraAnswered(granted: false))
        #expect(no.state.stage == .blocked(.cameraDenied) && no.effects == [.askCamera])
        let late = play(.choseDemo, .cameraAnswered(granted: true))
        #expect(late.state.stage == .live(.demo) && late.effects == [.run(.demo)])
    }

    @Test(arguments: [
        AppEvent.launched(hasDepthCamera: false, .undecided), .launched(hasDepthCamera: true, .denied),
    ]) func theDemoNeverAsksForTheCamera(launch: AppEvent) {
        let demo = play(launch, .choseDemo)
        #expect(demo.state.stage == .live(.demo) && demo.effects == [.run(.demo)])
        let back = play(launch, .choseDemo, .enteredBackground, .enteredForeground(.undecided))
        #expect(back.effects == [.run(.demo), .stop, .run(.demo)])
    }

    @Test func backgroundStopsAndForegroundStartsAfresh() {
        let camera = AppEvent.launched(hasDepthCamera: true, .granted)
        let back = play(camera, .enteredBackground, .enteredBackground, .enteredForeground(.granted), .enteredForeground(.granted))
        #expect(back.effects == [.run(.camera), .stop, .run(.camera)])
        let revoked = play(camera, .enteredBackground, .enteredForeground(.denied))
        #expect(revoked.state.stage == .blocked(.cameraDenied) && revoked.effects == [.run(.camera), .stop])
        let allowed = play(.launched(hasDepthCamera: true, .denied), .enteredBackground, .enteredForeground(.granted))
        #expect(allowed.effects == [.run(.camera)])
        #expect(play(.enteredForeground(.undecided)) == (AppState(), []))
    }

    @Test func aFailureInTheBackgroundDoesNotRestartTheCamera() {
        let result = play(.launched(hasDepthCamera: true, .granted), .sourceFailed("gone"), .enteredBackground, .enteredForeground(.granted))
        #expect(result.state.stage == .blocked(.failed("gone")) && result.effects == [.run(.camera), .stop])
    }

    @Test func anInterruptedCameraStaysAttachedSoItCanComeBack() {
        let camera = AppEvent.launched(hasDepthCamera: true, .granted)
        let paused = play(camera, .interrupted)
        #expect(paused.effects == [.run(.camera)])
        #expect(screen(paused.state, EngineReadout(), .finite(2)) == .paused(.interrupted))
        #expect(play(camera, .interrupted, .interruptionEnded).state.pauses.isEmpty)
        // Coming back starts a new session, which reports its own interruptions.
        let overlapping = play(camera, .interrupted, .enteredBackground, .enteredForeground(.granted))
        #expect(overlapping.state.pauses.isEmpty && overlapping.effects == [.run(.camera), .stop, .run(.camera)])
        #expect(play(.choseDemo, .interrupted).state.pauses.isEmpty)
    }

    @Test func fillingLastsUntilLightFromFiveMetresArrives() {
        let live = play(.choseDemo).state
        #expect(screen(live, EngineReadout(span: 0), .finite(2)) == .filling(remaining: 2.5))
        #expect(screen(live, EngineReadout(span: 2.5), .finite(2)) == .running)
        #expect(screen(live, EngineReadout(span: 2.5), .finite(1)) == .filling(remaining: 2.5))
        #expect(screen(live, EngineReadout(span: 0), .real) == .running)
    }
}

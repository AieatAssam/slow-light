import Foundation
import Testing
@testable import SlowLight

@Suite struct AppReducerTests {
    func play(_ events: AppEvent...) -> (state: AppState, effects: [AppEffect]) {
        var state = AppState()
        let effects = events.flatMap { reduce(&state, $0) }
        return (state, effects)
    }

    func launched(_ permission: CameraPermission, lidar: Bool = true, firstRunSeen: Bool = true) -> AppEvent {
        .launched(CameraAccess(hasDepthCamera: lidar, permission: permission), firstRunSeen: firstRunSeen)
    }

    @Test func launchFollowsWhatThePhoneCanDo() {
        let none = play(launched(.granted, lidar: false))
        #expect(none.state.stage == .blocked(.unsupported) && none.effects.isEmpty)
        let undecided = play(launched(.undecided))
        #expect(undecided.state.stage == .askingCamera && undecided.effects == [.askCamera])
        let granted = play(launched(.granted))
        #expect(granted.state.stage == .live(.camera) && granted.effects == [.run(.camera)])
        let denied = play(launched(.denied))
        #expect(denied.state.stage == .blocked(.cameraDenied) && denied.effects.isEmpty)
    }

    @Test func theAnswerToTheCameraQuestionDecides() {
        let yes = play(launched(.undecided), .cameraAnswered(granted: true))
        #expect(yes.state.stage == .live(.camera) && yes.effects == [.askCamera, .run(.camera)])
        let no = play(launched(.undecided), .cameraAnswered(granted: false))
        #expect(no.state.stage == .blocked(.cameraDenied) && no.effects == [.askCamera])
        let late = play(.choseDemo, .cameraAnswered(granted: true))
        #expect(late.state.stage == .live(.demo) && late.effects == [.run(.demo)])
    }

    @Test(arguments: [(false, CameraPermission.undecided), (true, .denied)])
    func theDemoNeverAsksForTheCamera(lidar: Bool, permission: CameraPermission) {
        let demo = play(launched(permission, lidar: lidar), .choseDemo)
        #expect(demo.state.stage == .live(.demo) && demo.effects == [.run(.demo)])
        let back = play(launched(permission, lidar: lidar), .choseDemo, .enteredBackground, .enteredForeground(.undecided))
        #expect(back.effects == [.run(.demo), .stopRecording, .stop, .run(.demo)])
    }

    @Test func theDemoLeadsBackToTheCamera() {
        func choose(_ permission: CameraPermission, lidar: Bool = true) -> (state: AppState, effects: [AppEffect]) {
            play(.choseDemo, .choseCamera(CameraAccess(hasDepthCamera: lidar, permission: permission)))
        }
        #expect(choose(.granted).effects == [.run(.demo), .stopRecording, .run(.camera)])
        let undecided = choose(.undecided)
        #expect(undecided.state.stage == .askingCamera)
        #expect(undecided.effects == [.run(.demo), .stopRecording, .stop, .askCamera])
        #expect(choose(.denied).state.stage == .blocked(.cameraDenied))
        #expect(choose(.granted, lidar: false).state.stage == .blocked(.unsupported))
    }

    @Test func backgroundStopsAndForegroundStartsAfresh() {
        let camera = launched(.granted)
        let back = play(camera, .enteredBackground, .enteredBackground, .enteredForeground(.granted), .enteredForeground(.granted))
        #expect(back.effects == [.run(.camera), .stopRecording, .stop, .run(.camera)])
        let revoked = play(camera, .enteredBackground, .enteredForeground(.denied))
        #expect(revoked.state.stage == .blocked(.cameraDenied))
        #expect(revoked.effects == [.run(.camera), .stopRecording, .stop])
        let allowed = play(launched(.denied), .enteredBackground, .enteredForeground(.granted))
        #expect(allowed.effects == [.run(.camera)])
        let early = play(.enteredForeground(.undecided))
        #expect(early.state == AppState() && early.effects.isEmpty)
    }

    @Test func aFailedCameraIsTriedOnceForEachReturn() {
        let failed: [AppEvent] = [launched(.granted), .sourceFailed("gone")]
        func effects(_ more: AppEvent...) -> [AppEffect] {
            var state = AppState()
            return (failed + more).flatMap { reduce(&state, $0) }
        }
        let start: [AppEffect] = [.run(.camera), .stopRecording, .stop]
        // A system question that goes away also reports the foreground.
        #expect(effects(.enteredForeground(.granted), .enteredForeground(.granted)) == start)
        #expect(effects(.enteredBackground, .enteredForeground(.granted), .sourceFailed("gone"), .enteredForeground(.granted))
            == start + start)
        #expect(effects(.choseCamera(CameraAccess(hasDepthCamera: true, permission: .granted))) == start + [.run(.camera)])
    }

    @Test func anInterruptedCameraStaysAttachedSoItCanComeBack() {
        let camera = launched(.granted)
        let paused = play(camera, .interrupted)
        #expect(paused.effects == [.run(.camera), .stopRecording])
        #expect(screen(paused.state, EngineReadout(), .finite(2)) == .paused(.interrupted))
        #expect(play(camera, .interrupted, .interruptionEnded).state.pauses.isEmpty)
        // Coming back starts a new session, which reports its own interruptions.
        let overlapping = play(camera, .interrupted, .enteredBackground, .enteredForeground(.granted))
        #expect(overlapping.state.pauses.isEmpty)
        #expect(overlapping.effects == [.run(.camera), .stopRecording, .stop, .run(.camera)])
        #expect(play(.choseDemo, .interrupted).state.pauses.isEmpty)
    }

    @Test func aHotPhonePausesUntilItHasCooledDown() {
        let hot = play(launched(.granted), .thermalChanged(.critical))
        #expect(hot.effects == [.run(.camera), .stopRecording, .stop])
        #expect(screen(hot.state, EngineReadout(), .finite(2)) == .paused(.thermal))
        let still = play(launched(.granted), .thermalChanged(.critical), .thermalChanged(.serious))
        #expect(still.state.pauses == [.thermal])
        let cool = play(launched(.granted), .thermalChanged(.critical), .thermalChanged(.fair))
        #expect(cool.state.pauses.isEmpty && cool.effects.last == .run(.camera))
        let hotAtLaunch = play(.thermalChanged(.critical), launched(.granted))
        #expect(hotAtLaunch.effects.isEmpty && hotAtLaunch.state.pauses == [.thermal])
    }

    @Test func onePauseEndingDoesNotEndAnother() {
        let away = play(launched(.granted), .thermalChanged(.critical), .enteredBackground, .enteredForeground(.granted))
        #expect(away.state.pauses == [.thermal] && away.state.running == nil)
        let cooledAway = play(launched(.granted), .thermalChanged(.critical), .enteredBackground, .thermalChanged(.nominal))
        #expect(cooledAway.state.pauses == [.background] && cooledAway.state.running == nil)
        // Heat ends the interrupted session, so nothing would report the end of the interruption.
        let hotCall = play(launched(.granted), .interrupted, .thermalChanged(.critical), .thermalChanged(.nominal))
        #expect(hotCall.state.pauses.isEmpty && hotCall.effects.last == .run(.camera))
    }

    @Test func aWarmPhoneDrawsHalfTheColour() {
        #expect(play(.thermalChanged(.fair)).state.colourScale == .full)
        let warm = play(.choseDemo, .thermalChanged(.serious))
        #expect(warm.state.colourScale == .half && warm.effects == [.run(.demo)])
        #expect(play(.thermalChanged(.serious), .thermalChanged(.fair)).state.colourScale == .full)
    }

    @Test func theFirstRunIsShownOverTheCameraOnce() {
        let first = play(launched(.granted, firstRunSeen: false))
        #expect(first.effects == [.run(.camera)])
        #expect(screen(first.state, EngineReadout(), .finite(2)) == .firstRun)
        let dismissed = play(launched(.granted, firstRunSeen: false), .dismissedFirstRun, .dismissedFirstRun)
        #expect(dismissed.effects == [.run(.camera), .saveFirstRunSeen])
        #expect(screen(dismissed.state, EngineReadout(span: 9), .finite(2)) == .running)
        #expect(screen(play(launched(.granted)).state, EngineReadout(span: 9), .finite(2)) == .running)
    }

    @Test func theDemoShowsNoFirstRunAndDoesNotUseItUp() {
        let demo = play(launched(.granted, firstRunSeen: false), .choseDemo)
        #expect(demo.effects == [.run(.camera), .stopRecording, .run(.demo)])
        #expect(screen(demo.state, EngineReadout(span: 9), .finite(2)) == .running)
        let back = play(
            launched(.granted, firstRunSeen: false), .choseDemo,
            .choseCamera(CameraAccess(hasDepthCamera: true, permission: .granted)))
        #expect(screen(back.state, EngineReadout(span: 9), .finite(2)) == .firstRun)
    }

    @Test func fillingLastsUntilLightFromFiveMetresArrives() {
        let live = play(.choseDemo).state
        #expect(screen(live, EngineReadout(span: 0), .finite(2)) == .filling(remaining: 2.5))
        #expect(screen(live, EngineReadout(span: 2.5), .finite(2)) == .running)
        #expect(screen(live, EngineReadout(span: 2.5), .finite(1)) == .filling(remaining: 2.5))
        #expect(screen(live, EngineReadout(span: 0), .real) == .running)
    }
}

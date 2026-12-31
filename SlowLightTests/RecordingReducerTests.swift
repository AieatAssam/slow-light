import Foundation
import Testing
@testable import SlowLight

@Suite struct RecordingReducerTests {
    let clip = URL(filePath: "/clip.mov")
    let start = Date(timeIntervalSince1970: 100)

    func play(_ events: RecordingEvent...) -> (state: RecordingState, effects: [RecordingEffect]) {
        var state = RecordingState.idle
        let effects = events.flatMap { reduce(&state, $0) }
        return (state, effects)
    }

    @Test func aClipGoesFromTheButtonToPhotos() {
        #expect(play(.toggle, .started(at: start)).state == .recording(since: start))
        let saved = play(.toggle, .started(at: start), .toggle, .finished(clip), .savedToPhotos)
        #expect(saved.state == .saved)
        #expect(saved.effects == [.start, .finish, .save(clip), .deleteFile(clip)])
        #expect(play(.toggle, .started(at: start), .toggle, .finished(clip), .savedToPhotos, .dismissed).state == .idle)
    }

    @Test(arguments: [RecordingEvent.toggle, .stop]) func stoppingWhileStartingStillEndsTheRecording(stop: RecordingEvent) {
        let result = play(.toggle, stop, .started(at: start))
        #expect(result.state == .finishing && result.effects == [.start, .finish])
    }

    @Test func stoppingTwiceFinishesOnce() {
        let result = play(.toggle, .started(at: start), .toggle, .stop, .toggle)
        #expect(result.state == .finishing && result.effects == [.start, .finish])
        #expect(play(.stop).effects.isEmpty)
    }

    @Test(arguments: [(RecordingEvent.photosDenied, UnsavedReason.photosDenied), (.failed("full"), .photosFailed)])
    func aClipThatPhotosRefusedIsKeptUntilTheUserIsDone(event: RecordingEvent, reason: UnsavedReason) {
        let refused = play(.toggle, .started(at: start), .toggle, .finished(clip), event)
        #expect(refused.state == .unsaved(clip, reason) && !refused.effects.contains(.deleteFile(clip)))
        let pressed = play(.toggle, .started(at: start), .toggle, .finished(clip), event, .toggle, .stop)
        #expect(pressed.state == .unsaved(clip, reason))
        let done = play(.toggle, .started(at: start), .toggle, .finished(clip), event, .dismissed)
        #expect(done.state == .idle && done.effects.last == .deleteFile(clip))
        let kept = play(.toggle, .started(at: start), .toggle, .finished(clip), event, .keptForLater)
        #expect(kept.state == .idle && kept.effects == [.start, .finish, .save(clip)])
    }

    @Test func aRefusedClipGoesBackToPhotos() {
        let recorded: [RecordingEvent] = [.toggle, .started(at: start), .toggle, .finished(clip)]
        func last(_ more: RecordingEvent...) -> (state: RecordingState, saves: Int) {
            var state = RecordingState.idle
            let effects = (recorded + more).flatMap { reduce(&state, $0) }
            return (state, effects.count { $0 == .save(clip) })
        }
        #expect(last(.failed("full"), .retry) == (.saving(clip), 2))
        #expect(last(.failed("full"), .retry, .savedToPhotos) == (.saved, 2))
        #expect(last(.photosDenied, .cameBackToApp) == (.saving(clip), 2))
        // Nothing that the user did elsewhere helps here, so it waits for the button.
        #expect(last(.failed("full"), .cameBackToApp) == (.unsaved(clip, .photosFailed), 1))
        #expect(last(.cameBackToApp, .retry) == (.saving(clip), 1))
    }

    @Test func aClipFoundAtLaunchIsSaved() {
        let found = play(.foundClip(clip), .savedToPhotos)
        #expect(found.state == .saved && found.effects == [.save(clip), .deleteFile(clip)])
    }

    @Test func aFailureSaysSoAndLetsTheUserTryAgain() {
        #expect(play(.toggle, .failed("no space")).state == .failed("no space"))
        #expect(play(.toggle, .stop, .failed("no space")).state == .failed("no space"))
        let again = play(.toggle, .started(at: start), .toggle, .failed("too short"), .toggle)
        #expect(again.state == .starting && again.effects == [.start, .finish, .start])
    }
}

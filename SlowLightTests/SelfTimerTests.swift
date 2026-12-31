import AudioToolbox
import Foundation
import Testing
@testable import SlowLight

extension GPUTests {
    @Suite(.serialized) @MainActor struct SelfTimerTests {
        private func ready(_ length: SelfTimer) async throws -> (FakePhone, AppModel) {
            let phone = try FakePhone()
            let model = try phone.makeModel()
            model.launch()
            model.speed = .finite(20)
            try await phone.camera.play(frames(0...0.4))
            model.timer.length = length
            return (phone, model)
        }

        @Test func theLengthGoesRound() {
            #expect([SelfTimer.off, .three, .ten].map(\.next) == [.three, .ten, .off])
        }

        @Test func itCountsAloudAndThenTakesThePhoto() async throws {
            let (phone, model) = try await ready(.ten)
            defer { phone.cleanUp() }
            model.pressPhoto()
            #expect(model.timer.countdown == .init(shot: .photo, seconds: 10) && model.photos.state == .idle)
            model.pressRecord()
            model.toggleFreeze()
            #expect(!model.isFrozen && !model.canFreeze, "the other buttons rest")
            #expect(try await eventually { model.photos.state == .taking })
            #expect(phone.announced == ["Photo in 10 seconds", "3", "2", "1"] && model.recording == .idle)
            #expect(phone.sounds == Array(repeating: .tick, count: 10) + [.shoot])
            // More than one, because the photo is asked for a moment after it says so.
            try await phone.camera.play(frames(0.434...0.6))
            #expect(try await eventually { model.photos.state == .saved })
        }

        @Test func onlyTheStartOfARecordingWaits() async throws {
            let (phone, model) = try await ready(.three)
            defer { phone.cleanUp() }
            model.pressRecord()
            #expect(model.recording == .idle)
            #expect(try await eventually { model.isRecording })
            #expect(phone.announced == ["Recording in 3 seconds", "2", "1"])
            #expect(phone.sounds == [.tick, .tick, .tick, .shoot])
            model.pressRecord()
            #expect(model.recording == .finishing && phone.sounds.count == 4, "stopping makes no sound")
        }

        @Test func theSamePressAgainCancels() async throws {
            let (phone, model) = try await ready(.three)
            defer { phone.cleanUp() }
            model.pressPhoto()
            model.pressPhoto()
            #expect(model.timer.countdown == nil && phone.announced.last == "Timer cancelled")
            try await Task.sleep(for: phone.second * 5)
            #expect(model.photos.state == .idle && model.photos.count == 0 && phone.sounds == [.tick])
        }

        @Test func aHeldMomentIsPhotographedAtOnce() async throws {
            let (phone, model) = try await ready(.ten)
            defer { phone.cleanUp() }
            model.toggleFreeze()
            model.pressPhoto()
            #expect(model.photos.state == .taking)
            #expect(try await eventually { model.photos.state == .saved })
            #expect(phone.sounds.isEmpty)
        }

        @Test func withoutATimerThereIsNoSound() async throws {
            let (phone, model) = try await ready(.off)
            defer { phone.cleanUp() }
            model.pressPhoto()
            #expect(model.photos.state == .taking && phone.sounds.isEmpty)
        }

        @Test(arguments: TimerSound.allCases) func theAppHoldsASoundTheSystemCanPlay(_ sound: TimerSound) throws {
            let file = try #require(sound.file)
            var id = SystemSoundID()
            #expect(AudioServicesCreateSystemSoundID(file as CFURL, &id) == kAudioServicesNoError)
            AudioServicesDisposeSystemSoundID(id)
        }

        /// Of two clips left from earlier, the second is due while the timer runs.
        @Test(arguments: [false, true]) func anEarlierClipWaitsForTheCountdown(_ cancelled: Bool) async throws {
            let phone = try FakePhone()
            defer { phone.cleanUp() }
            phone.second = .seconds(1.5)
            for byte in [UInt8(1), 2] {
                let clip = try phone.clips.startClip()
                try Data([byte]).write(to: clip)
                _ = try phone.clips.keep(clip)
            }
            let model = try phone.makeModel()
            model.launch()
            #expect(try await eventually { model.recording == .saved })
            phone.saveTakes = .seconds(60)
            model.timer.length = .three
            model.pressRecord()
            #expect(try await eventually { model.recording == .idle })
            if cancelled {
                model.pressRecord()
                #expect(phone.clips.waiting().count == 1 && model.recording.clip != nil, "its turn comes when the timer stops")
            } else {
                #expect(try await eventually { model.isRecording })
            }
        }

        enum End: CaseIterable { case background, interruption, heat, failure, demo }

        @Test(arguments: End.allCases) func whatEndsTheLivePictureCancelsIt(_ end: End) async throws {
            let (phone, model) = try await ready(.three)
            defer { phone.cleanUp() }
            model.pressRecord()
            switch end {
            case .background: model.leaveAndReturn()
            case .interruption: phone.camera.send(.interrupted)
            case .heat:
                phone.thermalState = .critical
                FakePhone.postThermalChange()
            case .failure: phone.camera.send(.failed("gone"))
            case .demo: model.send(.choseDemo)
            }
            #expect(model.timer.countdown == nil)
            try await Task.sleep(for: phone.second * 5)
            #expect(model.recording == .idle && phone.sounds == [.tick])
        }
    }
}

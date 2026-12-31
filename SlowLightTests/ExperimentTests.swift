import Testing
import UIKit
@testable import SlowLight

struct ExperimentTableTests {
    @Test func eachCanBeShownAndExplained() {
        #expect(Set(Experiment.all.map(\.title)).count == Experiment.all.count)
        for experiment in Experiment.all {
            #expect(UIImage(systemName: experiment.symbol) != nil, "\(experiment.symbol)")
            #expect(SpeedScale.steps.contains(experiment.speed) && experiment.speed != .real)
            for words in [experiment.instruction, experiment.inDemo] {
                #expect((1...2).contains(words.split(separator: ". ").count), "\(words)")
            }
        }
    }

    /// The clock on the far wall is what the words promise.
    @Test func theFarClockIsAsLateAsTheDemoSays() throws {
        let late = try #require(Experiment.all.first { $0.title == "Step out of the picture" })
        guard case .finite(let c) = late.speed else { return }
        #expect((DemoCaption.farClock / c).rounded() == 5)
    }
}

extension GPUTests {
    @Suite(.serialized) @MainActor struct ExperimentTests {
        @Test func choosingOneSetsTheSceneAndLetsGoOfAHeldMoment() async throws {
            let phone = try FakePhone()
            let model = try phone.makeModel()
            model.launch()
            model.speed = .finite(20)
            model.effects = [.headlight, .redShift]
            model.delayMap = true
            try await phone.camera.play(frames(0...0.4))
            model.toggleFreeze()
            #expect(model.isFrozen)
            let rainbow = try #require(Experiment.all.first { $0.title == "Rainbow hands" })
            model.choose(rainbow)
            #expect(!model.isFrozen && model.speed == .finite(2) && model.effects == .splitColours && !model.delayMap)
            #expect(model.experiment == rainbow && phone.announced.last == rainbow.instruction)
            model.send(.choseDemo)
            #expect(model.words(for: rainbow) == rainbow.inDemo)
            model.closeExperiment()
            #expect(model.experiment == nil && model.effects == .splitColours, "what it set stays")
        }

        /// It says how late things are at its own speed.
        @Test func theInstructionGoesWhenAnotherSpeedMakesItUntrue() async throws {
            let phone = try FakePhone()
            let model = try phone.makeModel()
            model.launch()
            let jump = try #require(Experiment.all.last)
            model.choose(jump)
            try await phone.camera.play(frames(0...0.4))
            model.speed = .finite(5)
            #expect(model.experiment == nil)
            model.speed = .finite(20)
            model.choose(jump)
            model.speed = jump.speed
            #expect(model.experiment == jump)
        }

        @Test func overAHeldMomentTheInstructionStaysAsTheSpeedChanges() async throws {
            let phone = try FakePhone()
            let model = try phone.makeModel()
            model.launch()
            let jump = try #require(Experiment.all.last)
            model.choose(jump)
            try await phone.camera.play(frames(0...3))
            model.toggleFreeze()
            #expect(model.isFrozen)
            model.speed = .finite(5)
            #expect(model.experiment == jump)
        }
    }
}

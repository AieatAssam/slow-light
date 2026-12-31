import Testing
@testable import SlowLight

@Suite struct SpeedScaleTests {
    @Test func theSliderIsLogarithmicAndEndsAtReal() {
        #expect(SpeedScale.speed(at: 0) == .finite(1))
        #expect(SpeedScale.speed(at: 0.9) == .finite(20))
        #expect(SpeedScale.speed(at: 0.96) == .finite(20))
        #expect(SpeedScale.speed(at: 1) == .real)
        guard case .finite(let middle) = SpeedScale.speed(at: 0.45) else { return #expect(Bool(false)) }
        #expect(abs(middle - 20.0.squareRoot()) < 1e-9)
    }

    @Test func positionAndSpeedAgree() {
        for speed in SpeedScale.steps {
            guard case .finite(let c) = speed else {
                #expect(SpeedScale.speed(at: SpeedScale.position(of: speed)) == .real)
                continue
            }
            guard case .finite(let back) = SpeedScale.speed(at: SpeedScale.position(of: speed)) else {
                Issue.record("\(c) became real")
                continue
            }
            #expect(abs(back - c) < 1e-9)
        }
    }

    @Test func voiceOverStepsThroughRoundSpeeds() {
        var speed = SpeedOfLight.finite(1), up = [speed]
        for _ in 0..<7 { speed = SpeedScale.step(from: speed, up: true); up.append(speed) }
        #expect(up == [.finite(1), .finite(2), .finite(3), .finite(5), .finite(10), .finite(20), .real, .real])
        #expect(SpeedScale.step(from: .finite(4.2), up: false) == .finite(3))
        #expect(SpeedScale.step(from: .finite(4.2), up: true) == .finite(5))
        #expect(SpeedScale.step(from: .real, up: false) == .finite(20))
        #expect(SpeedScale.step(from: .finite(1), up: false) == .finite(1))
    }

    @Test func everyStepHasItsOwnPaceAndTheRealSpeedNone() {
        #expect(SpeedScale.steps.map(SpeedScale.pace) == ["a slow walk", "a brisk walk", "a jog", "a run", "a sprint", "a car in town", nil])
        // The scale is logarithmic, and so is what is nearest: 1.42, not 1.5, is where a slow walk ends.
        #expect(SpeedScale.pace(of: .finite(1.4)) == "a slow walk" && SpeedScale.pace(of: .finite(1.43)) == "a brisk walk")
    }

    @Test func oneIsSingularWhereverTheFingerStops() {
        #expect(SpeedOfLight.finite(1.003).spoken == "1 metre per second")
        #expect(SpeedOfLight.finite(1.3).spoken == "1.3 metres per second")
        #expect((5 / 4.99).inSeconds == "1 second" && 1.25.inSeconds == "1.25 seconds")
        for position in stride(from: 0, through: 1, by: 0.0001) {
            let speed = SpeedScale.speed(at: position)
            for words in [speed.spoken, speed.fillTime.inSeconds] {
                #expect(!words.hasPrefix("1 metres") && !words.hasPrefix("1 seconds"), "\(speed)")
            }
        }
    }
}

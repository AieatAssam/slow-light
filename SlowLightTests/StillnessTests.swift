import Testing
@testable import SlowLight

@Suite struct StillnessTests {
    /// The first time at which the phone counts as still, at 30 frames a second.
    private func stillSince(_ sample: (Double) -> MotionSample?) -> Double? {
        var stillness = Stillness()
        return (0...90).map { Double($0) / 30 }.first { stillness.isStill(at: $0, sample($0)) }
    }

    @Test func aPhoneOnAStandIsStillAfterHalfASecond() {
        #expect(stillSince { MotionSample(time: $0, turning: 0.005, acceleration: 0.005) } == 0.5)
    }

    /// 2 degrees a second is a slow pan. A hand trembles more than a stand.
    @Test(arguments: [(2 * Double.pi / 180, 0.0), (0, 0.04)]) func aMovingPhoneIsNotStill(turning: Double, acceleration: Double) {
        #expect(stillSince { MotionSample(time: $0, turning: turning, acceleration: acceleration) } == nil)
    }

    @Test func aBumpStartsTheWaitAgain() {
        #expect(stillSince { MotionSample(time: $0, turning: $0 == 0.4 ? 1 : 0, acceleration: 0) } == 28.0 / 30)
    }

    /// A tap on the screen must not outlast the 0.25 s after which the history is cleared.
    @Test(arguments: [(1, 4), (3, 6), (60, 75)]) func aPhoneThatWasStillIsSoonStillAgainAfterABump(bumped: Int, framesLost: Int) {
        var stillness = Stillness()
        let lost = (0...300).filter { frame in
            let time = Double(frame) / 30
            let isMoving = (100..<100 + bumped).contains(frame)
            return !stillness.isStill(at: time, MotionSample(time: time, turning: 0, acceleration: isMoving ? 0.05 : 0)) && frame >= 100
        }
        #expect(lost.count == framesLost)
        if bumped == 1 { #expect(Double(lost.count) / 30 < TrackingGate.patience) }
    }

    @Test func aHandThatIsCalmForMomentsIsNotStill() {
        var stillness = Stillness()
        let still = (0...300).filter { frame in
            let isMoving = frame >= 60 && frame % 6 == 0
            return stillness.isStill(
                at: Double(frame) / 30, MotionSample(time: Double(frame) / 30, turning: isMoving ? 0.1 : 0, acceleration: 0))
        }
        #expect(still.last! < 60 + 20)
    }

    @Test func sensorsThatSayNothingProveNothing() {
        #expect(stillSince { _ in nil } == nil)
        #expect(stillSince { _ in MotionSample(time: 0, turning: 0, acceleration: 0) } == nil)
    }
}

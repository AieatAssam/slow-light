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

    @Test func sensorsThatSayNothingProveNothing() {
        #expect(stillSince { _ in nil } == nil)
        #expect(stillSince { _ in MotionSample(time: 0, turning: 0, acceleration: 0) } == nil)
    }
}

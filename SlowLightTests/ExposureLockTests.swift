import Testing
@testable import SlowLight

@Suite struct ExposureLockTests {
    /// The times at which the camera would be locked.
    func locks(_ frames: [(time: Double, tracking: Bool, adjusting: Bool)]) -> [Double] {
        var lock = ExposureLock()
        return frames.filter { lock.shouldLock(at: $0.time, trackingNormal: $0.tracking, isAdjusting: $0.adjusting) }.map(\.time)
    }

    @Test func locksOnceAfterHalfASecondOfCalm() {
        #expect(locks((0...20).map { (Double($0) / 10, true, false) }) == [0.5])
    }

    @Test func anyAdjustmentOrLostTrackingStartsTheWaitAgain() {
        #expect(locks((0...20).map { (Double($0) / 10, true, $0 == 4) }) == [1.0])
        #expect(locks((0...20).map { (Double($0) / 10, $0 != 4, false) }) == [1.0])
        #expect(locks((0...20).map { (Double($0) / 10, true, $0 % 4 == 0) }).isEmpty)
    }
}

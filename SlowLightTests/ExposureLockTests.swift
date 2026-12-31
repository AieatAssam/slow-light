import simd
import Testing
@testable import SlowLight

@Suite struct ExposureLockTests {
    /// The times at which the camera was locked and at which it was told to measure again, at 30 frames a second.
    func play(
        seconds: Double, adjusting: (Double) -> Bool = { _ in false }, _ tracking: (Double) -> Tracking
    ) -> (locked: [Double], measured: [Double]) {
        var lock = ExposureLock()
        var result = (locked: [Double](), measured: [Double]())
        for frame in 0...Int(seconds * 30) {
            let time = Double(frame) / 30
            switch lock.next(at: time, tracking(time), isAdjusting: adjusting(time)) {
            case .none: break
            case .lock: result.locked.append(time)
            case .measureAgain: result.measured.append(time)
            }
        }
        return result
    }

    private let here = translation(1, 2, 3) * yaw(0.7)

    @Test func locksOnceAfterHalfASecondOfCalm() {
        #expect(play(seconds: 60) { _ in .tracked(here) } == ([0.5], []))
    }

    @Test func anyAdjustmentOrLostTrackingStartsTheWaitAgain() {
        #expect(play(seconds: 5, adjusting: { $0 == 0.4 }) { _ in .tracked(here) }.locked == [28.0 / 30])
        #expect(play(seconds: 5) { $0 == 0.4 ? .lost : .tracked(here) }.locked == [28.0 / 30])
        #expect(play(seconds: 5, adjusting: { Int(($0 * 30).rounded()) % 12 == 0 }) { _ in .tracked(here) }.locked.isEmpty)
    }

    /// Opened over a desk, then propped up from the second to the fourth second.
    @Test(arguments: [(translation(0.6, 0, 0), true), (yaw(0.6), true), (translation(0.4, 0, 0) * yaw(0.45), false)])
    func aPhonePutDownElsewhereMeasuresAgainOnce(change: simd_double4x4, isElsewhere: Bool) {
        let result = play(seconds: 60) { time in
            let part = min(max((time - 2) / 2, 0), 1)
            let turn = simd_slerp(simd_quatd(matrix_identity_double4x4), simd_quatd(change), part)
            var moved = simd_double4x4(turn)
            moved.columns.3 = SIMD4(change.translation * part, 1)
            return .tracked(here * moved)
        }
        #expect(result.measured.count == (isElsewhere ? 1 : 0))
        #expect(result.locked.count == (isElsewhere ? 2 : 1))
        if isElsewhere { #expect((5.5...6.1).contains(result.measured[0]) && result.locked[1] - result.measured[0] < 0.6) }
    }

    @Test(arguments: [2.0, 10, 30]) func aSteadyPanNeverMeasuresAgain(degreesPerSecond: Double) {
        let result = play(seconds: 170) { .tracked(here * yaw($0 * degreesPerSecond * .pi / 180)) }
        #expect(result == ([0.5], []))
    }

    @Test func aSteadyWalkNeverMeasuresAgain() {
        #expect(play(seconds: 60) { .tracked(here * translation(0.1 * $0, 0, 0)) }.measured.isEmpty)
    }

    @Test func itLocksBeforeAPlainWallWhereThePlaceIsUnknown() {
        #expect(play(seconds: 60) { _ in .held } == ([0.5], []))
        #expect(play(seconds: 60) { $0 < 20 ? .held : .tracked(here) } == ([0.5], []))
    }

    /// Opened over a desk, then propped up before a plain wall, where ARKit may never find its place.
    @Test(arguments: [true, false]) func aPhoneThatMovedUnseenMeasuresAgainWhereItRests(isKnownOverTheDesk: Bool) {
        let result = play(seconds: 60) { time in
            time < 2 ? (isKnownOverTheDesk ? .tracked(here) : .held) : time < 4 ? .lost : .held
        }
        #expect(result.locked.count == 2 && result.measured.count == 1)
        let found = play(seconds: 60) { $0 < 2 ? .held : $0 < 4 ? .lost : .tracked(here) }
        #expect(found.locked.count == 2 && found.measured.count == 1)
    }

    /// Opened over a desk before ARKit knew the place, which it finds again soon after the phone is lifted.
    @Test(arguments: [0.2, 0.5, 0.8, 0.95]) func aPlaceFoundSoonAfterALiftMeasuresAgain(lostFor: Double) {
        let result = play(seconds: 60) { $0 < 2 ? .held : $0 < 2 + lostFor ? .lost : .tracked(here) }
        #expect(result.locked.count == 2 && result.measured.count == 1)
    }

    @Test func aPlaceLostWhileThePhoneLiesStillChangesNothing() {
        #expect(play(seconds: 60) { Int($0) % 7 < 3 ? .held : .tracked(here) } == ([0.5], []))
        #expect(play(seconds: 60) { $0 > 9 && $0 < 9.2 ? .lost : .tracked(here) } == ([0.5], []))
    }

    @Test func aBumpBeforeAPlainWallChangesNothing() {
        #expect(play(seconds: 60) { $0 > 10 && $0 < 10.6 ? .lost : .held } == ([0.5], []))
    }

    @Test func itWaitsForTheEndOfARecording() {
        var lock = ExposureLock()
        let measured = (0...600).map { Double($0) / 30 }.filter { time in
            lock.next(at: time, .tracked(time < 2 ? here : here * yaw(1)), isAdjusting: false, mayMeasureAgain: time >= 10) == .measureAgain
        }
        #expect(measured == [10])
    }

    @Test func aShakingHandMeasuresAgainToo() {
        let result = play(seconds: 10) {
            .tracked(here * translation($0 < 2 ? 0 : 1, 0.01 * sin($0 * 40), 0) * yaw(0.01 * sin($0 * 31)))
        }
        #expect(result.measured.count == 1 && result.locked.count == 2)
    }
}

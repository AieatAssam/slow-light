import Foundation
import simd
import Testing
@testable import SlowLight

struct SpecRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let speed: Double
    let expected: MarchOutcome
    let delay: Double
    /// Radial depth `age` seconds ago.
    let depth: @Sendable (Double) -> Double
}

/// SPEC.md section 2, kept word for word so it cannot drift with the marcher.
func specPseudocode(c: Double, fps: Double, dmax: Double, depth: (Int) -> Double) -> (k: Int, fellThrough: Bool) {
    let dt = 1 / fps
    let eps = 1.5 * c * dt + 0.1
    let N = Int((dmax / (c * dt)).rounded())
    for k in 0...N {
        let r = c * Double(k) * dt
        let d = min(depth(k), dmax)
        if d <= r + 1e-6 {
            let before = k == 0 ? d : min(depth(k - 1), dmax)
            let same = abs(d - before) < 0.05 + 0.04 * min(d, before)
            if r - d > (same ? eps : c * dt) { return (k - 1, false) }
            return (k, false)
        }
    }
    return (N, true)
}

@Suite struct MarcherTests {
    static let specRows = [
        SpecRow(testDescription: "wall at 4 m, c 2", speed: 2, expected: .hit(60), delay: 2) { _ in 4 },
        SpecRow(testDescription: "wall at 4 m, c 20", speed: 20, expected: .hit(6), delay: 0.2) { _ in 4 },
        SpecRow(testDescription: "object left 0.3 s ago", speed: 2, expected: .hit(15), delay: 0.5) {
            $0 > 0.3 - 1e-6 ? 1 : 5
        },
        SpecRow(testDescription: "object left 1.0 s ago", speed: 2, expected: .swept(29), delay: 0.97) {
            $0 > 1 - 1e-6 ? 1 : 5
        },
        SpecRow(testDescription: "object arrived 0.2 s ago", speed: 2, expected: .horizon(75), delay: 2.5) {
            $0 < 0.2 + 1e-6 ? 1 : 5
        },
        SpecRow(testDescription: "receding at 1 m/s", speed: 2, expected: .hit(30), delay: 1) { 3 - $0 },
        SpecRow(testDescription: "approaching at 1 m/s", speed: 2, expected: .hit(60), delay: 2) { 2 + $0 },
        SpecRow(testDescription: "approaching as fast as light", speed: 1, expected: .horizon(150), delay: 5) { 2 + $0 },
    ]

    @Test(arguments: specRows) func specSection2(_ row: SpecRow) throws {
        let plan = try #require(MarchPlan(
            newestFirst: slices(at: timestamps(152)), speed: SpeedOfLight(metresPerSecond: row.speed)))
        let sample = Marcher.march(plan) { k in
            let rho = plan.rows[k].reach
            return .sample(pointDistance: rho, depth: min(row.depth(plan.rows[k].age), 5), offRay: 0)
        }
        #expect(sample.outcome == row.expected)
        let k = try #require(sample.outcome.k)
        #expect(abs(plan.rows[k].age - row.delay) < 0.005)
    }

    @Test(arguments: [1.0, 2, 3, 7, 11, 20]) func matchesPseudocodeOnRandomHistories(c: Double) throws {
        let plan = try #require(MarchPlan(
            newestFirst: slices(at: timestamps(152)), speed: SpeedOfLight(metresPerSecond: c)))
        // Real timestamps have no single dt, so the plan runs to the first slice past 5 m where the spec rounds.
        let extraHorizonSlice = c == 7
        var random = Generator(state: UInt64(c))
        let jumpChance = 4 / Double(plan.rows.count)
        var outcomes = (hit: 0, swept: 0, horizon: 0)
        for _ in 0..<20_000 {
            var depth: [Double] = []
            var current = Double.random(in: 0.2...7, using: &random)
            while depth.count < plan.rows.count {
                if Double.random(in: 0...1, using: &random) < jumpChance { current = .random(in: 0.2...7, using: &random) }
                current = max(0.05, current + .random(in: -0.04...0.04, using: &random))
                depth.append(min(current, 5))
            }
            let spec = specPseudocode(c: c, fps: 30, dmax: 5) { depth[$0] }
            let ours = Marcher.march(plan) {
                .sample(pointDistance: plan.rows[$0].reach, depth: depth[$0], offRay: 0)
            }.outcome
            switch ours {
            case .hit: outcomes.hit += 1
            case .swept: outcomes.swept += 1
            case .horizon: outcomes.horizon += 1
            case .noData: Issue.record("a full history always resolves")
            }
            if extraHorizonSlice && spec.fellThrough {
                #expect(spec.k == 21 && (ours == .horizon(22) || ours == .hit(22) || ours == .swept(21)))
            } else {
                #expect(ours.k == spec.k)
            }
        }
        #expect(outcomes.hit > 500 && outcomes.swept > 500 && outcomes.horizon > 100)
    }

    @Test func planLengthFollowsSpeed() throws {
        for (c, last) in [(1.0, 150), (2, 75), (7, 22), (20, 8)] {
            let plan = try #require(MarchPlan(
                newestFirst: slices(at: timestamps(152)), speed: SpeedOfLight(metresPerSecond: c)))
            #expect(plan.rows.count == last + 1)
            #expect(plan.reachesLimit)
        }
        #expect(MarchPlan(newestFirst: slices(at: timestamps(3)), speed: .real) == nil)
        #expect(MarchPlan(newestFirst: [], speed: .finite(2)) == nil)
        #expect(SpeedOfLight(metresPerSecond: 0.2) == .finite(1))
        #expect(SpeedOfLight(metresPerSecond: 90) == .finite(20))
    }

    @Test func unknownSlicesAreSkipped() throws {
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(152)), speed: .finite(2)))
        let wall = Marcher.march(plan) { k in
            (10...20).contains(k) || k == 0
                ? .unknown : .sample(pointDistance: plan.rows[k].reach, depth: 4, offRay: 0)
        }
        #expect(wall == MarchSample(outcome: .hit(60), distance: 4))

        // The object at 1 m is first seen after an unknown stretch, so nothing shows that it moved across our ray.
        let hidden = Marcher.march(plan) { k in
            k < 40 ? .unknown : .sample(pointDistance: plan.rows[k].reach, depth: k < 60 ? 1 : 5, offRay: 0)
        }
        #expect(hidden.outcome == .horizon(75))

        let unknownAtLimit = Marcher.march(plan) { k in
            k == 75 ? .unknown : .sample(pointDistance: plan.rows[k].reach, depth: 5, offRay: 0)
        }
        #expect(unknownAtLimit == .noData)
    }

    @Test func aSliceWithoutAClearViewIsPassedOver() throws {
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(152)), speed: .finite(2)))
        func march(_ unclear: Set<Int>, _ depth: (Int) -> Double) -> MarchSample {
            Marcher.march(plan) { k in
                .sample(pointDistance: plan.rows[k].reach, depth: depth(k), offRay: 0, isClear: !unclear.contains(k))
            }
        }
        // The object at 1 m left after slice 30. Slices 26 to 29 saw the wall right beside it.
        #expect(march([26, 27, 28, 29]) { $0 < 30 ? 4 : 1 } == MarchSample(outcome: .swept(25), distance: 4))
        // Beside something that stands still nothing better was ever seen.
        #expect(march(Set(0...151)) { _ in 4 } == MarchSample(outcome: .hit(60), distance: 4))
        // The wall was reached while the view was not clear, and nothing crossed it.
        #expect(march(Set(55...70)) { _ in 4 } == MarchSample(outcome: .hit(54), distance: 4))
    }

    @Test func fillingShowsOnlyWhatHasArrived() throws {
        let plan = try #require(MarchPlan(newestFirst: slices(at: timestamps(31)), speed: .finite(2)))
        #expect(!plan.reachesLimit)
        func still(_ depth: Double) -> MarchOutcome {
            Marcher.march(plan) { .sample(pointDistance: plan.rows[$0].reach, depth: depth, offRay: 0) }.outcome
        }
        #expect(still(1) == .hit(15))
        #expect(still(3) == .noData)
        #expect(still(5) == .noData)
    }

    @Test func droppedBurstDoesNotSweepAStillWall() throws {
        var times = timestamps(100)
        times.removeSubrange(28...34)
        let plan = try #require(MarchPlan(newestFirst: slices(at: times), speed: .finite(2)))
        let sample = Marcher.march(plan) { .sample(pointDistance: plan.rows[$0].reach, depth: 2, offRay: 0) }
        #expect(sample.outcome == .hit(28))
        #expect(abs(sample.distance - 2) < 1e-9)
    }
}

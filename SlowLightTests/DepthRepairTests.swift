import Foundation
import Testing
@testable import SlowLight

@Suite struct DepthRepairTests {
    let width = 256, height = 192

    func repair(_ edit: (inout [Float], inout [UInt8]) -> Void) -> [Float] {
        var planar = [Float](repeating: 2, count: width * height)
        var confidence = [UInt8](repeating: 2, count: width * height)
        edit(&planar, &confidence)
        return DepthRepair.radial(
            planar: planar, confidence: confidence, width: width, height: height, intrinsics: testIntrinsics)
    }

    @Test func planarBecomesDistanceFromTheLens() {
        let radial = repair { _, _ in }
        #expect(abs(radial[96 * width + 128] - 2) < 1e-4)
        // Corner texel: x = (0.5/256 - 0.5) / 0.75, y = (0.5/192 - 0.5) / 1.
        #expect(abs(Double(radial[0]) - 2 * (0.6640625 * 0.6640625 + 0.4973958 * 0.4973958 + 1).squareRoot()) < 1e-4)
    }

    @Test func badTexelsTakeTheMedianOfGoodNeighbours() {
        let centre = 96 * width + 128
        for bad in [Float.nan, 0, -3, .infinity] {
            #expect(abs(repair { planar, _ in planar[centre] = bad }[centre] - 2) < 1e-3)
        }
        #expect(abs(repair { planar, confidence in
            planar[centre] = 4
            confidence[centre] = 0
        }[centre] - 2) < 1e-3)
    }

    @Test func aWideHoleIsUnknownButWideLowConfidenceKeepsItsValue() {
        let centre = 96 * width + 128
        let hole = repair { planar, _ in
            for y in 90...102 { for x in 122...134 { planar[y * self.width + x] = 0 } }
        }
        #expect(hole[centre] == DepthRepair.unknown)
        let dim = repair { planar, confidence in
            for i in planar.indices { planar[i] = 3; confidence[i] = 0 }
        }
        #expect(abs(dim[centre] - 3) < 1e-3)
    }

    @Test func onlyWhatIsBehindAnOutlineIsMarked() {
        // The left half is nearer. Beyond the outline, the wall slopes as one surface.
        let depth = (0..<width * height).map { index -> Float in
            index % width < 100 ? 1 : 3 + Float(index % width) * 0.001
        }
        let stored = DepthRepair.besideOutlines(depth, width: width, height: height)
        for index in stored.indices {
            #expect(stored[index] == ((100..<100 + DepthRepair.outlineReach).contains(index % width) ? -depth[index] : depth[index]))
        }
    }

    @Test func nothingIsStoredBeyondFiveMetres() {
        #expect(repair { planar, _ in for i in planar.indices { planar[i] = 9 } }.allSatisfy { $0 == 5 })
    }
}

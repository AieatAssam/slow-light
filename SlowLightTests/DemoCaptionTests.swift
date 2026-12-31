import Foundation
import simd
import Testing
@testable import SlowLight

struct DemoCaptionTests {
    @Test func theLagFollowsTheSpeed() {
        func text(_ c: Double) -> String { DemoCaption.text(speed: .finite(c), isFilling: false) }
        #expect(text(1).hasSuffix("The far one looks 4 seconds behind."))
        #expect(text(2).hasSuffix("The far one looks 2 seconds behind."))
        #expect(text(3).hasSuffix("The far one looks 1.3 seconds behind."))
        #expect(text(4).hasSuffix("The far one looks 1 second behind."))
        #expect(text(20).hasSuffix("The far one looks 0.2 seconds behind."))
    }

    @Test func nothingIsSaidAboutALagThatCannotBeSeen() {
        #expect(!DemoCaption.text(speed: .real, isFilling: false).contains("behind"))
        #expect(!DemoCaption.text(speed: .finite(2), isFilling: true).contains("far"))
    }

    /// Looks for the clock faces from where the demo's phone stands.
    @Test func theClocksAreWhereTheCaptionSaysAndInStep() throws {
        let lens = CameraPath.position
        for time in [0.0, 3, 11] {
            let things = SyntheticScene.room.primitives(time)
            // A clock's face is the only square, thin box of this colour.
            let faces = things.filter {
                $0.shape == ShapeBox.rawValue && $0.b.x == $0.b.y && simd_distance($0.colour, SIMD4(0.90, 0.86, 0.76, 1)) < 1e-4
            }
            let distances = faces.map { face in
                simd_distance(SIMD3<Double>(Double(face.a.x), Double(face.a.y), Double(face.a.z + face.b.z)), lens)
            }.sorted()
            try #require(distances.count == 2)
            #expect(abs(distances[0] - DemoCaption.nearClock) < 0.02)
            #expect(abs(distances[1] - DemoCaption.farClock) < 0.02)

            let hands = things.filter { simd_distance($0.colour, SIMD4(0.90, 0.24, 0.02, 1)) < 1e-4 }.map { hand in
                simd_normalize(SIMD2(hand.b.x - hand.a.x, hand.b.y - hand.a.y))
            }
            try #require(hands.count == 2)
            #expect(simd_distance(hands[0], hands[1]) < 1e-3)
        }
    }
}

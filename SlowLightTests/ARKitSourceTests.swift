import ARKit
import Metal
import Testing
@testable import SlowLight

@Suite @MainActor struct ARKitSourceTests {
    @Test func anInterruptionDoesNotWaitForTheOldPlace() throws {
        let source: any ARSessionDelegate = try ARKitSource(
            device: #require(MTLCreateSystemDefaultDevice()), smoothedDepth: false)
        #expect(source.sessionShouldAttemptRelocalization?(ARSession()) == false)
    }
}

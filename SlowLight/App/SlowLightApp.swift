import SwiftUI

@main
struct SlowLightApp: App {
    /// Unit tests run inside this app and need the GPU and the memory for themselves.
    private static let hostsUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    @State private var model = hostsUnitTests ? nil : try? AppModel()

    var body: some Scene {
        WindowGroup {
            if let model {
                RootView(model: model)
            } else {
                Color.black.ignoresSafeArea()
            }
        }
    }
}

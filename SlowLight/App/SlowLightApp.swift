import SwiftUI

@main
struct SlowLightApp: App {
    #if DEBUG
    /// Unit tests run inside this app and need the GPU and the memory for themselves.
    private static let hostsUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    private static let services = SystemServices.fromLaunchArguments()
    #else
    private static let hostsUnitTests = false
    private static let services = SystemServices.phone
    #endif

    @State private var model = hostsUnitTests ? nil : try? AppModel(services: services)

    var body: some Scene {
        WindowGroup {
            if let model {
                RootView(model: model)
                #if DEBUG
                    .overlay(alignment: .leading) { if Self.services.showsStats { StatsLine(model: model) } }
                #endif
            } else {
                Text(Self.hostsUnitTests ? "Running tests" : "Slow Light cannot use the graphics chip on this \(Device.name).")
            }
        }
    }
}

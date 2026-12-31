#if DEBUG
import Foundation
import SwiftUI

/// For checks on a phone. Only with `-stats YES`.
struct StatsLine: View {
    let model: AppModel
    @State private var text = "Counting"

    var body: some View {
        Text(text)
            .font(.caption2.monospaced())
            .foregroundStyle(.white)
            .padding(6)
            .background(.black.opacity(0.65))
            .allowsHitTesting(false)
            .accessibilityIdentifier("stats")
            .task {
                let clock = ContinuousClock()
                var before = (stats: model.stats, time: clock.now)
                while (try? await Task.sleep(for: .seconds(1))) != nil {
                    let now = (stats: model.stats, time: clock.now)
                    // A new source counts from zero again.
                    let frames = max(0, now.stats.ingested - before.stats.ingested)
                    text = line(now.stats, fps: Double(frames) / ((now.time - before.time) / .seconds(1)))
                    before = now
                }
            }
    }

    private func line(_ stats: EngineStats, fps: Double) -> String {
        let heat = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
        let memory = Self.footprint.map { "\($0 / 1_000_000) MB" } ?? "? MB"
        return """
            \(fps.formatted(.number.precision(.fractionLength(1)))) fps, \(stats.dropped) dropped, \(memory)
            heat \(heat), tracking \(stats.trackingNormal ? "normal" : "limited"), \
            exposure \(stats.exposureLocked ? "locked" : "free"), \
            colour \(stats.colourScale == .full ? "full" : "half")
            """
    }

    /// Bytes, as Xcode's memory gauge and the system's limit count them.
    private static var footprint: UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }
}
#endif

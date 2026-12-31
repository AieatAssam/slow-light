import Foundation
import simd

/// How the synthetic phone moves.
indirect enum CameraPath: Sendable {
    case still
    case pan(degreesPerSecond: Double, facingForwardAt: Double)
    case drift(metresPerSecond: Double, centredAt: Double)
    /// Turns as the first and moves as the second, as a hand does.
    case both(CameraPath, CameraPath)
    /// Follows a path from `seconds` before its time zero to as long after it, then back again.
    case backAndForth(CameraPath, seconds: Double)

    static let position = SIMD3(0, 1.35, 0)
    static let tiltDown = 5.0 * .pi / 180

    /// `turn` is how the sensor's image must be turned to stand upright.
    func pose(at time: Double, turn sensor: Viewpoint.Turn = .quarter) -> simd_double4x4 {
        var position = Self.position
        var turn = 0.0
        switch self {
        case .still: break
        case .both(let turning, let moving):
            var pose = turning.pose(at: time, turn: sensor)
            pose.columns.3 = moving.pose(at: time, turn: sensor).columns.3
            return pose
        case .backAndForth(let path, let seconds):
            let along = (time + seconds).truncatingRemainder(dividingBy: 4 * seconds)
            return path.pose(at: along <= 2 * seconds ? along - seconds : 3 * seconds - along, turn: sensor)
        case .pan(let rate, let centre): turn = rate * (time - centre) * .pi / 180
        case .drift(let speed, let centre): position.x += speed * (time - centre)
        }
        let heading = simd_quatd(angle: turn, axis: SIMD3(0, 1, 0)) * simd_quatd(angle: -Self.tiltDown, axis: SIMD3(1, 0, 0))
        let sensorRoll = simd_quatd(angle: -.pi / 2 * Double(sensor.rawValue), axis: SIMD3(0, 0, 1))
        var pose = simd_double4x4(heading * sensorRoll)
        pose.columns.3 = SIMD4(position, 1)
        return pose
    }
}

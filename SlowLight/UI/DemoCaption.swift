import Foundation

/// The demo room has two clocks in step, one near and one far. What the caption says about them follows from the speed.
enum DemoCaption {
    /// Metres from the lens to the middle of each clock's face, as the room is drawn.
    static let nearClock = 0.97
    static let farClock = 4.93

    static func text(speed: SpeedOfLight, isFilling: Bool) -> String {
        guard case .finite(let c) = speed else { return "Demo room. With no delay, the two clocks look in step." }
        let room = "Demo room. The two clocks are in step."
        // Until its light arrives, the far clock is not on screen.
        guard !isFilling else { return room }
        let lag = ((farClock - nearClock) / c * 10).rounded() / 10
        return "\(room) The far one looks \(lag.inSeconds) behind."
    }
}

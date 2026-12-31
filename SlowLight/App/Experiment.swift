/// Something to try, with the settings that show it best. One phone and at most one other person are enough. Whoever is in
/// the picture faces the back of the phone and cannot see the screen.
struct Experiment: Equatable, Identifiable {
    let title: String
    let symbol: String
    let speed: SpeedOfLight
    var effects = LightEffects()
    var delayMap = false
    /// For the live camera.
    let instruction: String
    /// The drawn room has nobody to ask, but shows the same.
    let inDemo: String

    var id: String { title }

    static let all = [
        Experiment(
            title: "Late by 2 seconds", symbol: "hands.clap", speed: .finite(2),
            instruction: "Ask someone 4 metres away to clap. You hear it at once and see it 2 seconds later.",
            inDemo: "Watch the figure wave by the far wall. You see every wave 2 seconds late."),
        Experiment(
            title: "Step out of the picture", symbol: "figure.walk.departure", speed: .finite(1),
            instruction: "Prop up the phone and stand 4 metres in front of it. Walk out of the picture and round to the screen, "
                + "which shows you leave 4 seconds after you did.",
            inDemo: "Watch the clock on the far wall. It is 5 metres away and shows the time of 5 seconds ago."),
        Experiment(
            title: "Race the light", symbol: "figure.run", speed: .finite(3),
            instruction: "Ask someone to walk away from 2 metres in front of you as you tap Pulse, and the next time to run. The light "
                + "goes at a jog: it catches a walker, and a faster runner only once they stop.",
            inDemo: "Tap Pulse. The flash goes at a jog, and lights the near clock long before the one on the far wall."),
        Experiment(
            title: "Red in retreat", symbol: "arrow.up.and.down.circle", speed: .finite(2), effects: .redShift,
            instruction: "Ask someone to walk away from you and come back. They redden on the way out and turn blue on the way back.",
            inDemo: "Watch the hanging ball. It reddens as it swings away and turns blue as it comes closer."),
        Experiment(
            title: "Rainbow hands", symbol: "hand.wave", speed: .finite(2), effects: .splitColours,
            instruction: "Ask someone 3 metres away to wave both arms. Red light arrives first and blue last, so moving arms get "
                + "coloured edges.",
            inDemo: "Watch the waving hand and the ball. Red light arrives first and blue last, so what moves gets coloured edges."),
        Experiment(
            title: "Light a corner", symbol: "hand.tap", speed: .finite(2),
            instruction: "Touch and hold a far corner in the picture. A flash starts there, and you see it about 2 seconds later as it "
                + "spreads through the room.",
            inDemo: "Touch and hold the clock on the far wall. A flash starts there, and you see it 2.5 seconds later as it spreads "
                + "through the room."),
        Experiment(
            title: "Freeze a jump", symbol: "figure.jumprope", speed: .finite(2),
            instruction: "Ask someone 4 metres away to jump, and tap Freeze when you see it. Slower light then shows an earlier moment, "
                + "and faster light a later one.",
            inDemo: "Tap Freeze, then move the slider. The far clock goes back with slower light and forward with faster light."),
    ]
}

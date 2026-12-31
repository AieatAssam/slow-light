import Observation

enum SelfTimer: Int, CaseIterable {
    case off = 0, three = 3, ten = 10

    var next: SelfTimer {
        switch self {
        case .off: .three
        case .three: .ten
        case .ten: .off
        }
    }
}

enum Shot: Equatable { case photo, recording }

/// Gives whoever pressed the button time to get into the picture.
@MainActor @Observable final class ShotTimer {
    struct Countdown: Equatable {
        let shot: Shot
        var seconds: Int
    }

    var length = SelfTimer.off
    private(set) var countdown: Countdown?

    @ObservationIgnored private let services: SystemServices
    @ObservationIgnored private var run: Task<Void, Never>?

    init(services: SystemServices) { self.services = services }

    /// Shoots at once without a timer. The same press again cancels, and no other shot can start meanwhile.
    func press(_ shot: Shot, shoot: @escaping @MainActor () -> Void) {
        if let countdown {
            if countdown.shot == shot { cancel() }
            return
        }
        guard length != .off else { return shoot() }
        countdown = Countdown(shot: shot, seconds: length.rawValue)
        services.announce("\(shot == .photo ? "Photo" : "Recording") in \(length.rawValue) seconds")
        services.playSound(.tick)
        run = Task { [weak self, second = services.second] in
            while (try? await Task.sleep(for: second)) != nil {
                guard let self, let left = countdown?.seconds else { return }
                guard left > 1 else {
                    countdown = nil
                    services.playSound(.shoot)
                    return shoot()
                }
                countdown?.seconds = left - 1
                services.playSound(.tick)
                if left <= 4 { services.announce("\(left - 1)") }
            }
        }
    }

    func cancel() {
        run?.cancel()
        guard countdown != nil else { return }
        countdown = nil
        services.announce("Timer cancelled")
    }
}

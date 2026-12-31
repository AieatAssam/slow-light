import QuartzCore

@MainActor protocol FrameClock: AnyObject {
    func start(_ tick: @escaping @MainActor (Double) -> Void)
    func stop()
}

@MainActor final class LiveClock: NSObject, FrameClock {
    private var link: CADisplayLink?
    private var tick: (@MainActor (Double) -> Void)?

    func start(_ tick: @escaping @MainActor (Double) -> Void) {
        stop()
        self.tick = tick
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        tick = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        tick?(link.timestamp)
    }
}

import Foundation
import Observation

struct UnsavedPhoto: Equatable {
    let file: URL
    let reason: UnsavedReason
}

/// Takes photos and brings them to Photos. Each is a file before Photos is asked, and stays one until it is there, because
/// iOS ends the app when its Photos access changes in Settings.
@MainActor @Observable final class PhotoTaker {
    enum State: Equatable {
        case idle, taking, saved, failed(String)
        /// Photos did not take it, and it waits in `unsaved`.
        case kept
    }

    private(set) var state = State.idle
    /// Pictures taken so far.
    private(set) var count = 0
    /// Oldest first.
    private(set) var unsaved: [UnsavedPhoto] = []
    private(set) var isWorking = false { didSet { if isWorking != oldValue { onWorkChange?() } } }

    @ObservationIgnored private let takePicture: @MainActor () async throws -> VideoFrame
    @ObservationIgnored private let services: SystemServices
    /// The app must not be stopped in the middle of its work.
    @ObservationIgnored var onWorkChange: (@MainActor () -> Void)?
    @ObservationIgnored private var tasks = 0 { didSet { isWorking = tasks > 0 } }
    @ObservationIgnored private var saving: Set<String> = []
    @ObservationIgnored private var resultTimer: Task<Void, Never>?

    init(services: SystemServices, takePicture: @escaping @MainActor () async throws -> VideoFrame) {
        self.services = services
        self.takePicture = takePicture
    }

    func take() {
        guard state != .taking else { return }
        show(.taking)
        work { [self] in
            do {
                let picture = try await takePicture()
                count += 1
                let data = try await PhotoWriter.heic(of: picture)
                let file = try services.photoFolder.startClip()
                try data.write(to: file, options: .atomic)
                let photo = try services.photoFolder.keep(file)
                show(.idle)
                await save(photo)
            } catch {
                show(.failed(error.localizedDescription))
            }
        }
    }

    /// At launch and on a return to the app. A photo that is still in hand is tried again only when Photos may take it now.
    func offerWaiting() {
        if services.photos.isAllowed() { unsaved.removeAll { $0.reason == .photosDenied } }
        let inHand = saving.union(unsaved.map(\.file.lastPathComponent))
        let waiting = services.photoFolder.waiting().filter { !inHand.contains($0.lastPathComponent) }
        guard !waiting.isEmpty else { return }
        saving.formUnion(waiting.map(\.lastPathComponent))
        work { [self] in for photo in waiting { await save(photo) } }
    }

    func retry() {
        guard let photo = takeFirstUnsaved() else { return }
        work { [self] in await save(photo) }
    }

    /// The photo stays in the app, which offers it again when the user comes back to it.
    func keepForLater() { _ = takeFirstUnsaved() }

    func delete() { takeFirstUnsaved().map(services.photoFolder.delete) }

    private func takeFirstUnsaved() -> URL? {
        if state == .kept { show(.idle) }
        return unsaved.isEmpty ? nil : unsaved.removeFirst().file
    }

    private func save(_ photo: URL) async {
        saving.insert(photo.lastPathComponent)
        defer { saving.remove(photo.lastPathComponent) }
        do {
            try await services.photos.save(photo)
            services.photoFolder.delete(photo)
            show(.saved)
        } catch {
            unsaved.append(UnsavedPhoto(
                file: photo, reason: error is PhotosSaver.AccessDenied ? .photosDenied : .photosFailed))
            show(.kept)
        }
    }

    private func work(_ job: @escaping @MainActor () async -> Void) {
        tasks += 1
        Task {
            await job()
            tasks -= 1
        }
    }

    private func show(_ new: State) {
        // The next photo is already on its way, and says what becomes of it.
        if state == .taking, new == .saved || new == .kept { return }
        state = new
        resultTimer?.cancel()
        switch new {
        case .idle, .taking: return
        case .saved: services.announce("Saved to Photos")
        case .kept: services.announce("Your photo is not in Photos yet")
        case .failed(let reason): services.announce(reason)
        }
        resultTimer = Task { [weak self] in
            if (try? await Task.sleep(for: .seconds(3))) != nil { self?.state = .idle }
        }
    }
}

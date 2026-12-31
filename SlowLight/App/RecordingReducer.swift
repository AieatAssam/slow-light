import Foundation

enum UnsavedReason: Equatable, Sendable { case photosDenied, photosFailed }

enum RecordingState: Equatable, Sendable {
    case idle
    case starting
    /// Stopped before the recorder was ready.
    case cancelling
    case recording(since: Date)
    case finishing
    case saving(URL)
    case unsaved(URL, UnsavedReason)
    case saved
    case failed(String)
}

enum RecordingEvent: Equatable, Sendable {
    case toggle
    case stop
    case started(at: Date)
    case finished(URL)
    /// A clip from an earlier recording that never reached Photos.
    case foundClip(URL)
    case photosDenied
    case savedToPhotos
    case failed(String)
    case retry
    /// With access to Photos, which the user may have allowed in Settings meanwhile.
    case cameBackToApp
    /// The clip stays in the app, which offers it again when the user comes back to it.
    case keptForLater
    case dismissed
}

enum RecordingEffect: Equatable, Sendable {
    case start
    case finish
    case save(URL)
    case deleteFile(URL)
}

func reduce(_ state: inout RecordingState, _ event: RecordingEvent) -> [RecordingEffect] {
    switch (state, event) {
    case (.idle, .toggle), (.saved, .toggle), (.failed, .toggle):
        state = .starting
        return [.start]
    case (.starting, .toggle), (.starting, .stop):
        state = .cancelling
    case (.starting, .started(let date)):
        state = .recording(since: date)
    case (.cancelling, .started), (.recording, .toggle), (.recording, .stop):
        state = .finishing
        return [.finish]
    case (.finishing, .finished(let url)), (.idle, .foundClip(let url)):
        state = .saving(url)
        return [.save(url)]
    case (.saving(let url), .savedToPhotos):
        state = .saved
        return [.deleteFile(url)]
    case (.saving(let url), .photosDenied):
        state = .unsaved(url, .photosDenied)
    case (.saving(let url), .failed):
        state = .unsaved(url, .photosFailed)
    case (.unsaved(let url, _), .retry), (.unsaved(let url, .photosDenied), .cameBackToApp):
        state = .saving(url)
        return [.save(url)]
    case (.unsaved, .keptForLater):
        state = .idle
    case (.unsaved(let url, _), .dismissed):
        state = .idle
        return [.deleteFile(url)]
    case (.starting, .failed(let reason)), (.cancelling, .failed(let reason)), (.finishing, .failed(let reason)):
        state = .failed(reason)
    case (.saved, .dismissed), (.failed, .dismissed):
        state = .idle
    default:
        break
    }
    return []
}

extension RecordingState {
    var isWorking: Bool {
        switch self {
        case .cancelling, .finishing, .saving: true
        default: false
        }
    }

    var canStart: Bool {
        switch self {
        case .idle, .saved, .failed: true
        default: false
        }
    }

    /// From the press until the last frame has been written.
    var needsLivePicture: Bool {
        switch self {
        case .starting, .cancelling, .recording, .finishing: true
        default: false
        }
    }

    /// The finished clip in hand.
    var clip: URL? {
        switch self {
        case .saving(let clip), .unsaved(let clip, _): clip
        default: nil
        }
    }
}

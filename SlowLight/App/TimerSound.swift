import AudioToolbox

/// Whoever is in the picture faces the back of the phone and cannot see the number. System sounds obey the silent switch and
/// leave other apps' music alone.
enum TimerSound: String, CaseIterable {
    case tick, shoot

    @MainActor private static var loaded: [TimerSound: SystemSoundID] = [:]

    var file: URL? { Bundle.main.url(forResource: rawValue, withExtension: "wav") }

    @MainActor func play() {
        if Self.loaded[self] == nil, let file {
            var id = SystemSoundID()
            if AudioServicesCreateSystemSoundID(file as CFURL, &id) == kAudioServicesNoError { Self.loaded[self] = id }
        }
        if let id = Self.loaded[self] { AudioServicesPlaySystemSound(id) }
    }
}

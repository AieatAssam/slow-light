import AVFoundation

/// Where clips and photos wait until they are in Photos. iOS ends the app when its Photos access changes in Settings, so a clip that
/// was refused must be found again at the next launch.
struct ClipFolder: Sendable {
    let directory: URL
    var fileType = "mov"

    static let app = ClipFolder(directory: .applicationSupportDirectory.appending(path: "Clips", directoryHint: .isDirectory))

    static let photos = ClipFolder(
        directory: .applicationSupportDirectory.appending(path: "Photos", directoryHint: .isDirectory), fileType: "heic")

    private static let unfinished = "Unfinished", finished = "Slow Light"

    /// A new file for each recording, so that a new one never touches what is left of another.
    func startClip(now: Date = .now) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return free("\(Self.unfinished) \(formatter.string(from: now))")
    }

    /// Gives a playable clip its own name, so that `waiting` finds it.
    func keep(_ clip: URL) throws -> URL {
        let kept = free(name(clip).replacing(Self.unfinished, with: Self.finished))
        try FileManager.default.moveItem(at: clip, to: kept)
        return kept
    }

    /// The end of the app, or a full disk, can cut a recording off. The seconds before that can be played.
    /// Throws when the file cannot be read now, which says nothing about what is in it.
    func isPlayable(_ clip: URL) async throws -> Bool {
        do {
            let (playable, length) = try await AVURLAsset(url: clip).load(.isPlayable, .duration)
            return playable && length > .zero
        } catch AVError.fileFailedToParse, AVError.fileFormatNotRecognized {
            return false
        }
    }

    /// Clips that are complete, oldest first.
    func waiting() -> [URL] { clips(areUnfinished: false) }

    /// The clip being recorded, and what is left of recordings that were cut off.
    func unfinished() -> [URL] { clips(areUnfinished: true) }

    func delete(_ clip: URL) { try? FileManager.default.removeItem(at: clip) }

    private func free(_ name: String) -> URL {
        var clip = file(name), number = 1
        while FileManager.default.fileExists(atPath: clip.path) {
            number += 1
            clip = file("\(name) \(number)")
        }
        return clip
    }

    private func file(_ name: String) -> URL { directory.appending(path: "\(name).\(fileType)") }

    private func clips(areUnfinished: Bool) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == fileType && $0.lastPathComponent.hasPrefix(Self.unfinished) == areUnfinished }
            .sorted { name($0).compare(name($1), options: .numeric) == .orderedAscending }
    }

    private func name(_ clip: URL) -> String { clip.deletingPathExtension().lastPathComponent }
}

import Foundation

/// Where clips wait until they are in Photos. iOS ends the app when its Photos access changes in Settings, so a clip that
/// was refused must be found again at the next launch.
struct ClipFolder: Sendable {
    let directory: URL

    static let app = ClipFolder(directory: .applicationSupportDirectory.appending(path: "Clips", directoryHint: .isDirectory))

    private var unfinished: URL { directory.appending(path: "unfinished.mov") }

    /// A free place to write the next clip.
    func startClip() throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: unfinished)
        return unfinished
    }

    /// Deletes what is left of a recording that the end of the app cut off. It cannot be played.
    func discardUnfinished() { delete(unfinished) }

    /// Gives a complete clip its own name, so that `waiting` finds it.
    func keep(_ clip: URL, now: Date = .now) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let kept = directory.appending(path: "Slow Light \(formatter.string(from: now)).mov")
        try? FileManager.default.removeItem(at: kept)
        try FileManager.default.moveItem(at: clip, to: kept)
        return kept
    }

    /// Complete clips, oldest first.
    func waiting() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "mov" && $0.lastPathComponent != unfinished.lastPathComponent }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func delete(_ clip: URL) { try? FileManager.default.removeItem(at: clip) }
}

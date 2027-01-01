#if DEBUG
import Foundation
import Metal
import os
import simd
import UIKit

/// Keeps what the camera delivered, so that tests on a Mac can play it again. Only with `-dump <seconds>`, and the
/// next start without it deletes them.
///
/// `Documents/dump/frames.json` lists the frames. `Documents/dump/<n>.bin` holds luma (960 x 720 bytes), chroma (480 x 360
/// pairs of bytes), depth (256 x 192 floats, metres from the camera plane) and confidence (256 x 192 bytes).
@MainActor final class DumpingSource: FrameSource {
    struct Entry: Codable {
        let timestamp: Double
        /// Sixteen numbers, column by column. Nil when the phone's place was not known.
        let pose: [Double]?
        /// fu, fv, cu, cv.
        let intrinsics: [Double]
        let exposureLocked: Bool
    }

    nonisolated static let folder = URL.documentsDirectory.appending(path: "dump")

    private let source: any FrameSource
    private let seconds: Double
    private var entries: [Entry] = []
    private var pictures: [Data] = []
    private var isLocked = false
    private var isDone = false

    init(_ source: any FrameSource, seconds: Double) {
        self.source = source
        self.seconds = seconds
    }

    func start(_ sink: @escaping @MainActor (SourceEvent) -> Void) throws {
        try source.start { [weak self] event in
            switch event {
            case .exposureLocked: self?.isLocked = true
            case .frame(let frame): self?.keep(frame)
            default: break
            }
            sink(event)
        }
    }

    func stop() { source.stop() }
    func keepExposure(_ isKept: Bool) { source.keepExposure(isKept) }
    func turn(to orientation: UIInterfaceOrientation) { source.turn(to: orientation) }

    private func keep(_ frame: CapturedFrame) {
        guard !isDone, isLocked else { return }
        if let first = entries.first, frame.timestamp - first.timestamp > seconds { return write() }
        let pose = frame.pose.map { m in [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] } }
        let k = frame.intrinsics
        entries.append(Entry(timestamp: frame.timestamp, pose: pose, intrinsics: [k.fu, k.fv, k.cu, k.cv], exposureLocked: isLocked))
        pictures.append(
            bytes(frame.luma, UInt8.self, width: 960, height: 720) + bytes(frame.chroma, UInt16.self, width: 480, height: 360)
                + bytes(frame.planarDepth, Float.self, width: DepthGrid.width, height: DepthGrid.height)
                + bytes(frame.confidence, UInt8.self, width: DepthGrid.width, height: DepthGrid.height))
    }

    private func bytes<T: BitwiseCopyable>(_ texture: any MTLTexture, _: T.Type, width: Int, height: Int) -> Data {
        let row = texture.width * MemoryLayout<T>.stride
        let all = [T](unsafeUninitializedCapacity: texture.width * texture.height) { buffer, count in
            texture.getBytes(
                buffer.baseAddress!, bytesPerRow: row, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
            count = buffer.count
        }
        let stepX = texture.width / width, stepY = texture.height / height
        let some = stepX == 1 && stepY == 1
            ? all : (0..<width * height).map { all[($0 / width) * stepY * texture.width + ($0 % width) * stepX] }
        return some.withUnsafeBytes { Data($0) }
    }

    private func write() {
        isDone = true
        do {
            try? FileManager.default.removeItem(at: Self.folder)
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            for (index, picture) in pictures.enumerated() {
                try picture.write(to: Self.folder.appending(path: "\(index).bin"))
            }
            try JSONEncoder().encode(entries).write(to: Self.folder.appending(path: "frames.json"))
            print("DUMP wrote \(entries.count) frames")
        } catch {
            print("DUMP failed: \(error)")
        }
        pictures = []
    }
}
#endif

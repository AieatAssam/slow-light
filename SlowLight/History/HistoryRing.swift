import Metal
import simd

/// The last 5 seconds at 30 fps. Only GPU commands write the textures; `clear` forgets the slices and keeps the memory.
@MainActor final class HistoryRing {
    static let capacity = 152
    nonisolated static let aspect = 4.0 / 3
    /// 160 MB for the whole ring.
    nonisolated static let smallColour = 720
    /// 630 MB, for a phone or tablet with memory to spare.
    nonisolated static let sharpColour = 1440

    let luma, chroma, radialDepth: any MTLTexture
    let colourWidth, colourHeight: Int
    private(set) var newestFirst: [SliceRecord] = []
    private var nextLayer = 0

    var span: Double {
        guard let newest = newestFirst.first, let oldest = newestFirst.last else { return 0 }
        return newest.timestamp - oldest.timestamp
    }

    init(device: any MTLDevice, colourHeight: Int = smallColour) throws {
        self.colourHeight = colourHeight
        colourWidth = Int(Double(colourHeight) * Self.aspect)
        luma = try device.makeTexture(
            .r8Unorm, width: colourWidth, height: colourHeight, layers: Self.capacity)
        chroma = try device.makeTexture(
            .rg8Unorm, width: colourWidth / 2, height: colourHeight / 2, layers: Self.capacity)
        radialDepth = try device.makeTexture(
            .r16Float, width: DepthGrid.width, height: DepthGrid.height, layers: Self.capacity)
    }

    func push(
        timestamp: Double, pose: simd_double4x4, intrinsics: NormalizedIntrinsics, colourScale: ColourScale
    ) -> SliceRecord {
        let slice = SliceRecord(
            timestamp: timestamp, pose: pose, intrinsics: intrinsics, colourScale: colourScale, layer: nextLayer)
        if newestFirst.count == Self.capacity { newestFirst.removeLast() }
        newestFirst.insert(slice, at: 0)
        nextLayer = (nextLayer + 1) % Self.capacity
        return slice
    }

    func clear() {
        newestFirst.removeAll(keepingCapacity: true)
    }
}

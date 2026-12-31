// swift tools/sound/make_sounds.swift        writes the two sounds of the self-timer into the app
import Foundation

let rate = 44_100.0

/// High, because a phone's loudspeaker is loudest there and the listener stands 4 metres away.
func tone(_ hertz: Double, seconds: Double) -> [Int16] {
    (0..<Int(rate * seconds)).map { index in
        let t = Double(index) / rate
        // Rises in 2 ms and has died away at the end, so that neither end clicks.
        let loudness = min(t / 0.002, 1) * exp(-5 * t / seconds) * min((seconds - t) / 0.01, 1)
        return Int16(0.9 * loudness * sin(2 * .pi * hertz * t) * Double(Int16.max))
    }
}

func wav(_ samples: [Int16]) -> Data {
    var data = Data()
    func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    let size = UInt32(samples.count * 2)
    data += Data("RIFF".utf8); add(36 + size); data += Data("WAVEfmt ".utf8)
    add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate) * 2); add(UInt16(2)); add(UInt16(16))
    data += Data("data".utf8); add(size)
    samples.forEach(add)
    return data
}

let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../SlowLight/Sounds").standardized
try wav(tone(2000, seconds: 0.08)).write(to: folder.appending(path: "tick.wav"))
try wav(tone(2700, seconds: 0.45)).write(to: folder.appending(path: "shoot.wav"))

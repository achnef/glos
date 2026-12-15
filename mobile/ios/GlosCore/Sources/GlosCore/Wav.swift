import Foundation

public enum Wav {
    public static let rate = 16_000

    /// 16-bit PCM mono WAV from 16 kHz samples.
    public static func data(samples: [Int16], rate: Int = rate) -> Data {
        var d = Data(capacity: 44 + samples.count * 2)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let dataLen = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataLen)
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataLen)
        for s in samples { withUnsafeBytes(of: s.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }

    public static func durationMs(sampleCount: Int, rate: Int = rate) -> Int { sampleCount * 1000 / rate }

    /// Cuts silence at the start and end (keeping a short margin), so less audio is uploaded and transcribed.
    public static func trimSilence(_ s: [Int16], rate: Int = rate, threshold: Int16 = 600, marginMs: Int = 250) -> [Int16] {
        let win = rate / 50 // 20 ms windows
        guard s.count > win * 4 else { return s }
        func loud(_ i: Int) -> Bool {
            let end = min(s.count, i + win)
            for j in i..<end where abs(Int(s[j])) > Int(threshold) { return true }
            return false
        }
        var first = 0
        while first < s.count && !loud(first) { first += win }
        guard first < s.count else { return s } // all quiet: leave it to the server
        var last = ((s.count - 1) / win) * win
        while last > first && !loud(last) { last -= win }
        let margin = rate * marginMs / 1000
        let lo = max(0, first - margin), hi = min(s.count, last + win + margin)
        return Array(s[lo..<hi])
    }

    /// Loudness of a chunk of 16-bit samples, 0…1 (RMS scaled so normal speech fills the meter).
    public static func level(_ chunk: UnsafeBufferPointer<Int16>) -> Double {
        guard !chunk.isEmpty else { return 0 }
        var sum: Double = 0
        for v in chunk { let f = Double(v) / 32768; sum += f * f }
        return min(1, (sum / Double(chunk.count)).squareRoot() * 7)
    }
}

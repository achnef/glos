import Foundation

/// Live dictation: decides where to cut finished pieces of speech while the person is still talking,
/// so each piece can be transcribed in the background and only a short tail is left at the end.
public enum Segmenter {
    /// Offset in `pending` (audio not yet sent) at which to cut a piece, or nil to keep waiting.
    /// Cuts in a pause after at least 3 s; after 10 s without a pause, cuts at the quietest moment.
    public static func cut(_ pending: [Int16], rate: Int = Wav.rate, quiet: Int = 900) -> Int? {
        let minLen = rate * 3, maxLen = rate * 10, win = rate / 5 // 200 ms windows
        guard pending.count >= minLen + win else { return nil }
        var best = -1, bestPeak = Int.max
        var i = minLen
        while i + win <= pending.count {
            var peak = 0
            for j in i..<(i + win) { let v = abs(Int(pending[j])); if v > peak { peak = v } }
            if peak < bestPeak { bestPeak = peak; best = i }
            i += win / 2
        }
        guard best >= 0 else { return nil }
        if bestPeak < quiet || pending.count >= maxLen { return best + win / 2 }
        return nil
    }
}

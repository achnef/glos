import Foundation

/// Live dictation: decides where to cut finished pieces of speech while the person is still talking,
/// so each piece can be transcribed in the background and only a short tail is left at the end.
public enum Segmenter {
    /// Offset in `pending` (audio not yet sent) at which to cut a piece, or nil to keep waiting.
    /// Cuts in a real pause (400 ms) after at least 4 s; after 15 s without one, cuts at the quietest moment.
    /// Short dips between words are not pauses: cutting there splits words and the pieces come back garbled.
    public static func cut(_ pending: [Int16], rate: Int = Wav.rate, quiet: Int = 900) -> Int? {
        let minLen = rate * 4, maxLen = rate * 15, win = rate * 2 / 5 // 400 ms windows
        guard pending.count >= minLen + win else { return nil }
        var best = -1, bestPeak = Int.max, loudest = 0
        var k = 0
        while k + win <= pending.count {
            for j in k..<(k + win) { let v = abs(Int(pending[j])); if v > loudest { loudest = v } }
            k += win
        }
        var i = minLen
        while i + win <= pending.count {
            var peak = 0
            for j in i..<(i + win) { let v = abs(Int(pending[j])); if v > peak { peak = v } }
            if peak < bestPeak { bestPeak = peak; best = i }
            i += win / 4
        }
        guard best >= 0 else { return nil }
        if bestPeak < max(quiet, loudest / 8) || pending.count >= maxLen { return best + win / 2 }
        return nil
    }
}

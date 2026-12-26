import Foundation
import GlosCore

/// Dictation done entirely inside the keyboard: audio from `WebMic`, words from Glosay Cloud
/// (streamed while you speak when streaming is on), text inserted right where you are typing.
@MainActor
final class InPlaceDictation {
    private var samples: [Int16] = []
    private(set) var peak: Double = 0
    private(set) var level: Double = 0
    private var stream: RealtimeStream?
    private var streamSent = 0
    private var gen = 0
    /// A failed connection is tried once more, with a new key.
    private var retried = false

    /// Text so far from the stream, for the caption.
    var onText: ((String) -> Void)?
    /// Live words won't come this time; the text still arrives at the end.
    var onNoLiveText: (() -> Void)?

    /// Gets the streaming key early (keyboard on screen), so the first words don't wait for it.
    func warm() {
        let server = Shared.server
        Task.detached(priority: .utility) {
            guard let token = try? await Account.shared.bearer() else { return }
            _ = await CloudClient(server: server, code: token).realtimeTicket()
        }
    }

    func begin() {
        gen += 1
        samples = []
        peak = 0
        level = 0
        stream?.cancel()
        stream = nil
        retried = false
        connect(fresh: false)
    }

    private func connect(fresh: Bool) {
        stream = nil
        streamSent = 0
        let g = gen
        let server = Shared.server, language = Shared.speechLanguage
        let vocab = Store.shared.personal.vocab
        Task.detached(priority: .userInitiated) {
            guard let token = try? await Account.shared.bearer() else { return }
            let client = CloudClient(server: server, code: token)
            guard let ticket = await client.realtimeTicket(fresh: fresh) else {
                await MainActor.run { if g == self.gen { self.onNoLiveText?() } }
                await client.warm()
                return
            }
            await MainActor.run {
                guard g == self.gen else { return }
                let s = RealtimeStream(ticket: ticket, language: language, vocab: vocab)
                s.onText = { [weak self] text in Task { @MainActor in if g == self?.gen { self?.onText?(text) } } }
                s.open()
                self.stream = s
                self.flush()
            }
        }
    }

    func add(_ chunk: [Int16], peak p: Double) {
        samples += chunk
        // Measured on the samples themselves, the same way as the app's session.
        let l = chunk.withUnsafeBufferPointer { Wav.level($0) }
        level = max(l, p)
        peak = max(peak, level)
        flush()
    }

    private func flush() {
        guard let s = stream else { return }
        if s.failed {
            stream = nil
            if retried { onNoLiveText?() } else { retried = true; connect(fresh: true) }
            return
        }
        guard streamSent < samples.count else { return }
        s.append(Array(samples[streamSent...]))
        streamSent = samples.count
    }

    func cancel() {
        gen += 1
        stream?.cancel()
        stream = nil
        samples = []
    }

    /// Finishes and returns (text, error code) the same way the app's session reports them.
    func finish(style: TextRules.Style) async -> (String, String) {
        gen += 1
        let all = samples
        let stream = self.stream
        let sent = min(streamSent, all.count)
        self.stream = nil
        samples = []
        if Wav.durationMs(sampleCount: all.count) < 350 { stream?.cancel(); return ("", "short") }
        if peak < 0.03 && (stream == nil || stream!.failed) { stream?.cancel(); return ("", "silence") }
        let server = Shared.server
        let language = Shared.speechLanguage, rewrite = Shared.rewrite
        let tone = Shared.toneFor(style)
        let personal = Store.shared.personal
        let durationMs = Wav.durationMs(sampleCount: all.count)
        let keepHistory = Shared.saveHistory
        return await Task.detached(priority: .userInitiated) { () -> (String, String) in
            var text = "", err = ""
            do {
                let token = try await Account.shared.bearer()
                let client = CloudClient(server: server, code: token)
                var streamed: String?
                Shared.lastServerTiming = ""
                Shared.lastLiveWaitMs = 0
                if let stream, !stream.failed {
                    stream.append(Array(all[sent...]))
                    let waitStart = Date()
                    if let t = await stream.end(timeout: stream.finalWait)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty,
                       // Automatic language: a stream in a language the person doesn't speak is dropped, and the
                       // recording goes to the server, which checks the language and redoes it.
                       !(language.isEmpty && Languages.isWrongLanguage(t, spoken: Shared.spokenLanguages)) {
                        streamed = t
                    }
                    Shared.lastLiveWaitMs = Int(Date().timeIntervalSince(waitStart) * 1000)
                } else {
                    stream?.cancel()
                }
                if let streamed {
                    text = try await client.finishText(streamed, language: language, style: style,
                                                       rewrite: rewrite, tone: tone, personal: personal)
                } else {
                    text = try await client.dictateFast(wav: Wav.data(samples: Wav.trimSilence(all)), language: language,
                                                        style: style, rewrite: rewrite, tone: tone, personal: personal)
                }
            } catch let e as CloudError {
                switch e.kind {
                case .noCode: err = "nocode"
                case .badCode: err = "badcode"
                case .tooLong: err = "toolong"
                case .limit: err = "limit"
                case .blocked: err = "blocked"
                case .network: err = "offline"
                case .server: err = "server"
                }
            } catch let e as AuthError {
                err = e.kind == .wrongLogin ? "badcode" : "offline"
            } catch {
                err = "server"
            }
            if keepHistory && !text.isEmpty {
                Store.shared.addHistory(HistoryItem(ts: Date().timeIntervalSince1970, app: style == .chat ? "Czat" : "",
                                                    text: text, words: TextRules.wordCount(text), ms: durationMs))
            }
            if !text.isEmpty { Shared.wordsTotal += TextRules.wordCount(text); Shared.noteDictated(text) }
            return (text, err)
        }.value
    }
}

import ActivityKit
import AVFoundation
import GlosCore
import Speech
import UIKit

/// Keeps the microphone ready while you use other apps, so the Glosay keyboard can dictate.
/// iOS does not let keyboards use the microphone; the app listens for the keyboard instead.
/// iOS only lets an app turn the microphone on while it is open, so the session must be started
/// in the app once; after that it keeps running (and comes back after calls or Siri) until it ends.
@MainActor
final class DictationSession: ObservableObject {
    static let shared = DictationSession()

    @Published private(set) var active = false
    @Published private(set) var busy = false
    @Published var lastError: String?
    @Published var historyVersion = 0

    /// The session ends by itself after this long without dictation, to save battery (set in Account).
    /// "Until I turn it off" (0) never times out.
    var idleLimit: TimeInterval {
        let m = Shared.sessionMinutes
        return m <= 0 ? .infinity : TimeInterval(m) * 60
    }

    private let engine = AVAudioEngine()
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Wav.rate), channels: 1, interleaved: true)!
    private let buffer = SampleBuffer()
    private var heartbeat: Timer?
    private var lastUse = Date()
    private var job = 0

    /// A call, Siri or another app took the microphone; we try to get it back.
    private var paused = false
    private var pausedAt = Date()
    private var lastResumeTry = Date.distantPast

    /// The Lock Screen / Dynamic Island indicator (ActivityKit, iOS 16.2+).
    private var liveActivity: AnyObject?

    private init() {
        DarwinBus.observe(DarwinBus.start) { [weak self] in Task { @MainActor in self?.beginCapture() } }
        DarwinBus.observe(DarwinBus.stop) { [weak self] in Task { @MainActor in self?.endCapture() } }
        DarwinBus.observe(DarwinBus.cancel) { [weak self] in Task { @MainActor in self?.cancelCapture() } }
        DarwinBus.observe(DarwinBus.warm) { [weak self] in Task { @MainActor in self?.warmNow() } }
        DarwinBus.observe(DarwinBus.endSession) { [weak self] in Task { @MainActor in self?.stop() } }
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            Task { @MainActor in
                if type == .began { self?.interrupted() } else if type == .ended { self?.tryResume() }
            }
        }
        nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            // Headphones plugged in or out, Bluetooth connected: the input format changed.
            Task { @MainActor in if self?.active == true && self?.paused == false { _ = self?.startEngine() } }
        }
        nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in if self?.active == true { self?.tryResume(force: true) } }
        }
    }

    func start() {
        guard !active else { lastUse = Date(); return }
        lastError = nil
        // Live caption: Apple's speech recognition on the phone (asked once, while the app is open).
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined { SFSpeechRecognizer.requestAuthorization { _ in } }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth])
            try s.setActive(true)
            guard startEngine() else { throw CloudError(.server, "no microphone") }
        } catch {
            lastError = L("Nie udało się włączyć mikrofonu. Sprawdź uprawnienia w Ustawieniach.",
                          "Couldn't start the microphone. Check permissions in Settings.")
            engine.inputNode.removeTap(onBus: 0)
            return
        }
        active = true
        paused = false
        lastUse = Date()
        Shared.heartbeat = Date().timeIntervalSince1970
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        startLiveActivity()
    }

    /// (Re)installs the tap with the current input format and starts the engine.
    @discardableResult
    private func startEngine() -> Bool {
        engine.stop()
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, let converter = AVAudioConverter(from: format, to: target) else { return false }
        let sink = buffer
        let target = self.target
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { pcm, _ in
            sink.process(pcm, converter: converter, target: target)
        }
        engine.prepare()
        do { try engine.start(); return true } catch { return false }
    }

    func stop() {
        heartbeat?.invalidate()
        heartbeat = nil
        stopLive()
        buffer.stop()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        Shared.heartbeat = 0
        active = false
        paused = false
        endLiveActivity()
    }

    // MARK: interruptions

    private func interrupted() {
        guard active else { return }
        paused = true
        pausedAt = Date()
        cancelCapture()
        // The keyboard sees "not ready" until the microphone is back.
        Shared.heartbeat = 0
    }

    /// Tries to get the microphone back after a call, Siri or another app.
    private func tryResume(force: Bool = false) {
        guard active, paused || force else { return }
        lastResumeTry = Date()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            guard startEngine() else { return }
            paused = false
            lastUse = Date()
            Shared.heartbeat = Date().timeIntervalSince1970
        } catch {
            // iPhone may not let us back yet; tick() tries again.
        }
    }

    private func tick() {
        guard active else { return }
        if paused {
            if Date().timeIntervalSince(pausedAt) > 15 * 60 { stop(); return } // gave up
            if Date().timeIntervalSince(lastResumeTry) > 5 { tryResume() }
            return
        }
        if !buffer.capturing && !busy && Date().timeIntervalSince(lastUse) > idleLimit { stop(); return }
        Shared.heartbeat = Date().timeIntervalSince1970
    }

    // MARK: Lock Screen indicator

    private func startLiveActivity() {
        if #available(iOS 16.2, *) {
            guard liveActivity == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            liveActivity = try? Activity.request(attributes: GlosSessionAttributes(),
                                                 content: .init(state: .init(ready: true), staleDate: nil))
        }
    }

    private func endLiveActivity() {
        if #available(iOS 16.2, *) {
            let a = liveActivity as? Activity<GlosSessionAttributes>
            liveActivity = nil
            // Also end any indicator left from an earlier run of the app.
            Task {
                await a?.end(nil, dismissalPolicy: .immediate)
                for other in Activity<GlosSessionAttributes>.activities { await other.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }

    // MARK: capture

    private var lastWarm = Date.distantPast

    private func beginCapture() {
        guard active, !paused else { return }
        lastUse = Date()
        buffer.start()
        startLive()
        startStream()
        warmNow()
    }

    private func cancelCapture() {
        stopLive()
        buffer.stop()
    }

    /// Refreshes the sign-in if needed and warms the connection and server, so the text comes back
    /// as soon as the person lets go. Called when the keyboard opens and when recording starts.
    func warmNow() {
        guard active, Date().timeIntervalSince(lastWarm) > 20 else { return }
        lastWarm = Date()
        let server = Shared.server
        Task.detached(priority: .userInitiated) {
            let token = (try? await Account.shared.bearer()) ?? ""
            await CloudClient(server: server, code: token).warm()
            // Also the streaming key, so live words start without waiting for it.
            _ = await CloudClient(server: server, code: token).realtimeTicket()
        }
    }

    // MARK: live dictation

    /// Pieces cut at pauses while the person speaks, each transcribed in the background.
    private var liveTimer: Timer?
    private var liveCut = 0
    private var liveTasks: [Task<String?, Never>] = []
    private var liveParts: [String?] = []
    /// Bumped for every new dictation, so late answers from an older one are ignored.
    private var liveGen = 0

    /// Streaming dictation (when Glosay Cloud has it switched on): audio goes to Mistral while you speak.
    private var stream: RealtimeStream?
    private var streamSent = 0
    private var streamRetried = false
    private var lastStreamPost = Date.distantPast

    private func startStream(fresh: Bool = false) {
        let gen = liveGen
        let server = Shared.server, language = Shared.speechLanguage
        let vocab = Store.shared.personal.vocab
        Task.detached(priority: .userInitiated) {
            guard let token = try? await Account.shared.bearer(),
                  let ticket = await CloudClient(server: server, code: token).realtimeTicket(fresh: fresh) else { return }
            await MainActor.run {
                guard gen == self.liveGen, self.buffer.capturing else { return }
                let s = RealtimeStream(ticket: ticket, language: language, vocab: vocab)
                s.onText = { [weak self] text in
                    Task { @MainActor in self?.showStreamText(text, gen: gen) }
                }
                s.open()
                self.stream = s
                self.streamSent = 0
                self.sendStreamAudio()
            }
        }
    }

    private func sendStreamAudio() {
        guard let s = stream, !s.failed else { return }
        let fresh = buffer.copy(from: streamSent)
        streamSent += fresh.count
        s.append(fresh)
    }

    /// The streamed words are better than the on-device preview, so they take over the caption.
    private func showStreamText(_ text: String, gen: Int) {
        guard gen == liveGen, buffer.capturing else { return }
        if captionTask != nil { stopCaption() }
        guard Date().timeIntervalSince(lastStreamPost) > 0.1 else { return }
        lastStreamPost = Date()
        Shared.partial = text.trimmingCharacters(in: .whitespaces)
        DarwinBus.post(DarwinBus.partial)
    }

    private func startLive() {
        stopLive()
        Shared.partial = ""
        startCaption()
        // Without the on-device preview, say so (the cloud pieces below fill in after the first pause).
        Shared.noLivePreview = captionTask == nil
        DarwinBus.post(DarwinBus.partial)
        liveTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.liveTick() }
        }
    }

    private func stopLive() {
        stopCaption()
        stream?.cancel()
        stream = nil
        streamSent = 0
        liveGen += 1
        streamRetried = false
        liveTimer?.invalidate()
        liveTimer = nil
        liveCut = 0
        liveTasks = []
        liveParts = []
    }

    private func liveTick() {
        if let s = stream, !s.failed { sendStreamAudio(); return }
        // One more try with a new key; until then the phone's own preview and the pieces below carry on.
        if stream != nil, !streamRetried, buffer.capturing, liveCut == 0 {
            streamRetried = true
            stream = nil
            startStream(fresh: true)
            return
        }
        guard buffer.capturing, liveTasks.count < 20 else { return }
        let pending = buffer.copy(from: liveCut)
        // Short dictations go to the cloud whole at release: more accurate than joined pieces.
        // Without the on-device preview, pieces start at the first pause (after 4 s) so some text shows while speaking.
        let firstPiece = captionTask == nil ? Wav.rate * 4 : Wav.rate * 15
        guard liveCut > 0 || pending.count >= firstPiece else { return }
        guard let off = Segmenter.cut(pending) else { return }
        let piece = Array(pending[0..<off])
        liveCut += off
        let index = liveParts.count
        let gen = liveGen
        liveParts.append(nil)
        let server = Shared.server, language = Shared.speechLanguage
        let personal = Store.shared.personal
        let task = Task.detached(priority: .userInitiated) { () -> String? in
            guard let token = try? await Account.shared.bearer() else { return nil }
            return try? await CloudClient(server: server, code: token)
                .transcribePiece(wav: Wav.data(samples: Wav.trimSilence(piece)), language: language, personal: personal)
        }
        liveTasks.append(task)
        Task { @MainActor in
            let text = await task.value
            guard gen == self.liveGen, index < self.liveParts.count else { return } // a newer dictation started
            self.liveParts[index] = text ?? ""
            // The on-device caption is word by word; the pieces only fill in when it isn't available.
            guard self.captionTask == nil else { return }
            Shared.partial = self.liveParts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            DarwinBus.post(DarwinBus.partial)
        }
    }

    // MARK: live caption (on-device Apple speech recognition, preview only)

    private var captionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var captionTask: SFSpeechRecognitionTask?
    private var lastCaptionPost = Date.distantPast

    /// Word-by-word preview while the person speaks. Runs only on the phone (never sends audio to Apple);
    /// the final text still comes from Glosay Cloud. Skipped when on-device recognition isn't available.
    private func startCaption() {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return }
        let regions = ["pl": "pl-PL", "en": "en-US", "uk": "uk-UA", "cs": "cs-CZ", "sk": "sk-SK", "de": "de-DE",
                       "es": "es-ES", "fr": "fr-FR", "it": "it-IT", "pt": "pt-PT", "nl": "nl-NL"]
        let locale = Locale(identifier: regions[Shared.captionLanguage] ?? "pl-PL")
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        captionRequest = request
        buffer.onBuffer = { [weak request] pcm in request?.append(pcm) }
        let gen = liveGen
        captionTask = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let text = result?.bestTranscription.formattedString, !text.isEmpty else { return }
            Task { @MainActor in
                guard let self, gen == self.liveGen, Date().timeIntervalSince(self.lastCaptionPost) > 0.15 else { return }
                self.lastCaptionPost = Date()
                Shared.partial = text
                DarwinBus.post(DarwinBus.partial)
            }
        }
    }

    private func stopCaption() {
        buffer.onBuffer = nil
        captionRequest?.endAudio()
        captionTask?.cancel()
        captionRequest = nil
        captionTask = nil
    }

    // MARK: dictating inside the app (Scratchpad)

    @Published private(set) var recordingHere = false

    /// Starts listening for the app itself (not the keyboard). Returns false if the microphone couldn't start.
    @discardableResult
    func startHere() -> Bool {
        if !active { start() }
        if paused { tryResume() }
        guard active, !paused else { return false }
        recordingHere = true
        beginCapture()
        return true
    }

    func cancelHere() {
        guard recordingHere else { return }
        recordingHere = false
        cancelCapture()
    }

    /// Stops listening and hands back (text, error code) for the Scratchpad.
    func finishHere(_ done: @escaping @MainActor (String, String) -> Void) {
        guard recordingHere else { return }
        recordingHere = false
        finish(style: .notes, keepHistory: false, done)
    }

    private func endCapture() {
        finish(style: Shared.style, keepHistory: true) { text, err in
            Shared.publish(result: text, error: err)
            DarwinBus.post(DarwinBus.done)
        }
    }

    private func finish(style: TextRules.Style, keepHistory: Bool, _ deliver: @escaping @MainActor (String, String) -> Void) {
        guard active, buffer.capturing else { return }
        lastUse = Date()
        let samples = buffer.stop()
        let cut = min(liveCut, samples.count)
        let tasks = liveTasks
        let stream = self.stream
        let sent = min(streamSent, samples.count)
        self.stream = nil // keep it open for the final text
        stopLive()
        if Wav.durationMs(sampleCount: samples.count) < 350 { stream?.cancel(); deliver("", "short"); return }
        // Too quiet and nothing streamed: nothing was said. (Words from the stream always win.)
        if buffer.peak < 0.03 && (stream == nil || stream!.failed) { stream?.cancel(); deliver("", "silence"); return }
        busy = true
        job += 1
        let myJob = job
        let server = Shared.server
        let language = Shared.speechLanguage, rewrite = Shared.rewrite
        let tone = Shared.toneFor(style)
        let personal = Store.shared.personal
        let durationMs = Wav.durationMs(sampleCount: samples.count)
        Task.detached(priority: .userInitiated) {
            var text = "", err = ""
            do {
                let token = try await Account.shared.bearer()
                let client = CloudClient(server: server, code: token)
                // Streaming: the words are (almost) ready; only the cleanup is left.
                var streamed: String?
                Shared.lastServerTiming = ""
                Shared.lastLiveWaitMs = 0
                if let stream, !stream.failed {
                    stream.append(Array(samples[sent...]))
                    let waitStart = Date()
                    if let t = await stream.end(timeout: stream.finalWait)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                        // Automatic language: a stream that came out in a language the person doesn't speak is
                        // dropped, and the recording goes to the server, which checks the language and redoes it.
                        if !(language.isEmpty && Languages.isWrongLanguage(t, spoken: Shared.spokenLanguages)) {
                            streamed = t
                        }
                    }
                    Shared.lastLiveWaitMs = Int(Date().timeIntervalSince(waitStart) * 1000)
                }
                if let streamed {
                    text = try await client.finishText(streamed, language: language, style: style,
                                                       rewrite: rewrite, tone: tone, personal: personal)
                } else {
                // Live dictation: the earlier pieces are (mostly) done already; send only the tail.
                var parts: [String] = []
                var piecesOK = !tasks.isEmpty
                for t in tasks {
                    if let p = await t.value { parts.append(p) } else { piecesOK = false; break }
                }
                if piecesOK {
                    var tail = Wav.trimSilence(Array(samples[cut...]))
                    if tail.count < Wav.rate / 2 { tail += [Int16](repeating: 0, count: Wav.rate / 2 - tail.count) }
                    let prefix = parts.filter { !$0.isEmpty }.joined(separator: " ")
                    text = try await client.dictateFast(wav: Wav.data(samples: tail), language: language, style: style,
                                                        rewrite: rewrite, tone: tone, personal: personal, prefix: prefix)
                } else {
                    text = try await client.dictateFast(wav: Wav.data(samples: Wav.trimSilence(samples)), language: language, style: style,
                                                        rewrite: rewrite, tone: tone, personal: personal)
                }
                }
            } catch let e as CloudError {
                err = Self.code(for: e.kind)
            } catch let e as AuthError {
                err = e.kind == .wrongLogin ? "badcode" : "offline"
            } catch {
                err = "server"
            }
            if keepHistory && !text.isEmpty && Shared.saveHistory {
                Store.shared.addHistory(HistoryItem(ts: Date().timeIntervalSince1970, app: style == .chat ? "Czat" : "",
                                                    text: text, words: TextRules.wordCount(text), ms: durationMs))
            }
            await MainActor.run {
                guard myJob == self.job else { return }
                self.busy = false
                if !text.isEmpty { Shared.wordsTotal += TextRules.wordCount(text); Shared.noteDictated(text) }
                deliver(text, err)
                self.historyVersion += 1
            }
        }
    }

    nonisolated static func code(for kind: CloudError.Kind) -> String {
        switch kind {
        case .noCode: return "nocode"
        case .badCode: return "badcode"
        case .tooLong: return "toolong"
        case .limit: return "limit"
        case .blocked: return "blocked"
        case .network: return "offline"
        case .server: return "server"
        }
    }
}

/// Collects 16 kHz samples from the audio thread while the keyboard's microphone is held.
final class SampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Int16] = []
    private var on = false
    private var lastLevelWrite = Date.distantPast
    private(set) var peak: Double = 0

    var capturing: Bool { lock.lock(); defer { lock.unlock() }; return on }

    /// Live caption: receives the microphone's own buffers while capturing.
    private var forward: ((AVAudioPCMBuffer) -> Void)?
    var onBuffer: ((AVAudioPCMBuffer) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return forward }
        set { lock.lock(); forward = newValue; lock.unlock() }
    }

    /// Samples captured so far from `index` on (live dictation reads the part not yet sent).
    func copy(from index: Int) -> [Int16] {
        lock.lock(); defer { lock.unlock() }
        guard index < samples.count else { return [] }
        return Array(samples[index...])
    }

    func start() {
        lock.lock(); samples.removeAll(keepingCapacity: true); peak = 0; on = true; lock.unlock()
    }

    @discardableResult
    func stop() -> [Int16] {
        lock.lock(); defer { lock.unlock() }
        on = false
        Shared.level = 0
        return samples
    }

    func process(_ pcm: AVAudioPCMBuffer, converter: AVAudioConverter, target: AVAudioFormat) {
        guard capturing else { return }
        onBuffer?(pcm)
        let capacity = AVAudioFrameCount(Double(pcm.frameLength) * target.sampleRate / pcm.format.sampleRate + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return pcm
        }
        guard error == nil, let data = out.int16ChannelData?[0], out.frameLength > 0 else { return }
        let chunk = UnsafeBufferPointer(start: data, count: Int(out.frameLength))
        // Level for the keyboard's waveform and the silence check, measured on the converted samples,
        // so it works whatever format the microphone delivers (some routes don't give float audio).
        let level = Wav.level(chunk)
        lock.lock(); peak = max(peak, level); lock.unlock()
        if Date().timeIntervalSince(lastLevelWrite) > 0.08 {
            lastLevelWrite = Date()
            Shared.level = level
        }
        lock.lock()
        if on && samples.count < Wav.rate * 115 { samples.append(contentsOf: chunk) }
        lock.unlock()
    }
}

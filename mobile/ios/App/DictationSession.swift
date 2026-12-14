import AVFoundation
import GlosCore
import UIKit

/// Keeps the microphone ready while you use other apps, so the Głos keyboard can dictate.
/// iOS does not let keyboards use the microphone; the app listens for the keyboard instead.
@MainActor
final class DictationSession: ObservableObject {
    static let shared = DictationSession()

    @Published private(set) var active = false
    @Published private(set) var busy = false
    @Published var lastError: String?
    @Published var historyVersion = 0

    /// The session ends by itself after this long without dictation, to save battery (set in Account).
    var idleLimit: TimeInterval { TimeInterval(Shared.sessionMinutes) * 60 }

    private let engine = AVAudioEngine()
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Wav.rate), channels: 1, interleaved: true)!
    private let buffer = SampleBuffer()
    private var heartbeat: Timer?
    private var lastUse = Date()
    private var job = 0

    private init() {
        DarwinBus.observe(DarwinBus.start) { [weak self] in Task { @MainActor in self?.beginCapture() } }
        DarwinBus.observe(DarwinBus.stop) { [weak self] in Task { @MainActor in self?.endCapture() } }
        DarwinBus.observe(DarwinBus.cancel) { [weak self] in Task { @MainActor in self?.buffer.stop() } }
        DarwinBus.observe(DarwinBus.warm) { [weak self] in Task { @MainActor in self?.warmNow() } }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            if type == .began { Task { @MainActor in self?.stop() } }
        }
    }

    func start() {
        guard !active else { lastUse = Date(); return }
        lastError = nil
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth])
            try s.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, let converter = AVAudioConverter(from: format, to: target) else {
                throw CloudError(.server, "no microphone")
            }
            let sink = buffer
            let target = self.target
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { pcm, _ in
                sink.process(pcm, converter: converter, target: target)
            }
            engine.prepare()
            try engine.start()
        } catch {
            lastError = L("Nie udało się włączyć mikrofonu. Sprawdź uprawnienia w Ustawieniach.",
                          "Couldn't start the microphone. Check permissions in Settings.")
            engine.inputNode.removeTap(onBus: 0)
            return
        }
        active = true
        lastUse = Date()
        Shared.heartbeat = Date().timeIntervalSince1970
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        heartbeat?.invalidate()
        heartbeat = nil
        buffer.stop()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        Shared.heartbeat = 0
        active = false
    }

    private func tick() {
        guard active else { return }
        if !buffer.capturing && !busy && Date().timeIntervalSince(lastUse) > idleLimit { stop(); return }
        Shared.heartbeat = Date().timeIntervalSince1970
    }

    private var lastWarm = Date.distantPast

    private func beginCapture() {
        guard active else { return }
        lastUse = Date()
        buffer.start()
        warmNow()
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
        }
    }

    // MARK: dictating inside the app (Scratchpad)

    @Published private(set) var recordingHere = false

    /// Starts listening for the app itself (not the keyboard). Returns false if the microphone couldn't start.
    @discardableResult
    func startHere() -> Bool {
        if !active { start() }
        guard active else { return false }
        recordingHere = true
        beginCapture()
        return true
    }

    func cancelHere() {
        guard recordingHere else { return }
        recordingHere = false
        buffer.stop()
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
        if Wav.durationMs(sampleCount: samples.count) < 350 { deliver("", "short"); return }
        if buffer.peak < 0.03 { deliver("", "silence"); return }
        busy = true
        job += 1
        let myJob = job
        let server = Shared.server
        let language = Shared.language, rewrite = Shared.rewrite
        let tone = Shared.toneFor(style)
        let personal = Store.shared.personal
        let durationMs = Wav.durationMs(sampleCount: samples.count)
        Task.detached(priority: .userInitiated) {
            var text = "", err = ""
            do {
                let token = try await Account.shared.bearer()
                let client = CloudClient(server: server, code: token)
                text = try await client.dictateFast(wav: Wav.data(samples: Wav.trimSilence(samples)), language: language, style: style,
                                                    rewrite: rewrite, tone: tone, personal: personal)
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
                if !text.isEmpty { Shared.wordsTotal += TextRules.wordCount(text) }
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
        // Level for the keyboard's waveform.
        if let ch = pcm.floatChannelData?[0], pcm.frameLength > 0 {
            var sum: Float = 0
            for i in 0..<Int(pcm.frameLength) { sum += ch[i] * ch[i] }
            let level = min(1.0, Double(sqrt(sum / Float(pcm.frameLength))) * 7)
            lock.lock(); peak = max(peak, level); lock.unlock()
            if Date().timeIntervalSince(lastLevelWrite) > 0.08 {
                lastLevelWrite = Date()
                Shared.level = level
            }
        }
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
        lock.lock()
        if on && samples.count < Wav.rate * 115 { samples.append(contentsOf: chunk) }
        lock.unlock()
    }
}

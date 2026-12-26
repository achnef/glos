import Foundation

/// Streaming dictation: sends the microphone to Mistral's realtime model while the person speaks,
/// so the text is ready when they let go. Glosay Cloud hands out a short-lived key
/// (`CloudClient.realtimeTicket`); the real API key never reaches the phone.
/// Anything unexpected marks the stream as failed and the app uses the normal one-request dictation.
public final class RealtimeStream: @unchecked Sendable {
    public struct Ticket: Sendable, Equatable {
        public let token: String
        public let url: URL
        public let delayMs: Int
        /// When the key stops working; nil if the server didn't say.
        public let expires: Date?

        public init(token: String, url: URL, delayMs: Int, expires: Date? = nil) {
            self.token = token; self.url = url; self.delayMs = delayMs; self.expires = expires
        }

        /// True while the key can start one more dictation (which may last two minutes).
        public func usable(at now: Date = Date()) -> Bool {
            guard let expires else { return false }
            return expires.timeIntervalSince(now) > 150
        }

        static func date(_ v: Any?) -> Date? {
            if let n = v as? Double { return Date(timeIntervalSince1970: n) }
            guard let s = v as? String else { return nil }
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        }

        /// Parses GET /v1/realtime. Only Mistral's own address is accepted, so a bad answer can't send audio elsewhere.
        public static func parse(_ data: Data) -> Ticket? {
            guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = j["token"] as? String, !token.isEmpty,
                  let s = j["url"] as? String, let url = URL(string: s),
                  url.scheme == "wss", url.host == "api.mistral.ai" else { return nil }
            let delay = (j["delay_ms"] as? Int) ?? 480
            return Ticket(token: token, url: url, delayMs: delay, expires: date(j["expires_at"]))
        }
    }

    /// Keeps the last key in memory, so a dictation connects at once instead of asking the server first.
    final class TicketCache: @unchecked Sendable {
        static let shared = TicketCache()
        private let lock = NSLock()
        private var key = ""
        private var ticket: Ticket?

        func get(_ key: String, now: Date = Date()) -> Ticket? {
            lock.lock(); defer { lock.unlock() }
            guard key == self.key, let t = ticket, t.usable(at: now) else { return nil }
            return t
        }

        func set(_ key: String, _ t: Ticket?) {
            lock.lock(); self.key = key; ticket = t; lock.unlock()
        }
    }

    public enum Event: Equatable {
        case delta(String)
        case done(String)
        case error(String)
        case other
    }

    // MARK: messages (static so they can be tested)

    public static func sessionUpdate(language: String, vocab: [String], delayMs: Int) -> String {
        var session: [String: Any] = [
            "audio_format": ["encoding": "pcm_s16le", "sample_rate": Wav.rate] as [String: Any],
            "target_streaming_delay_ms": delayMs,
        ]
        // The person's main (or forced) language as the hint; "auto" without one leaves it open.
        if Languages.known.contains(language) { session["language"] = language }
        if !vocab.isEmpty { session["context_bias"] = Array(vocab.prefix(100)) }
        return json(["type": "session.update", "session": session])
    }

    public static func appendMessage(_ samples: [Int16]) -> String {
        let data = samples.withUnsafeBufferPointer { p -> Data in
            var out = Data(capacity: p.count * 2)
            for s in p { let v = UInt16(bitPattern: s.littleEndian); out.append(UInt8(v & 0xff)); out.append(UInt8(v >> 8)) }
            return out
        }
        return json(["type": "input_audio.append", "audio": data.base64EncodedString()])
    }

    public static let endMessage = #"{"type":"input_audio.end"}"#

    public static func parse(_ text: String) -> Event {
        guard let data = text.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = j["type"] as? String else { return .other }
        switch type {
        case "transcription.text.delta": return .delta(j["text"] as? String ?? "")
        case "transcription.done": return .done(j["text"] as? String ?? "")
        case "error":
            let e = j["error"] as? [String: Any]
            return .error((e?["message"] as? String) ?? (j["message"] as? String) ?? "error")
        default: return .other
        }
    }

    private static func json(_ o: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: connection

    private let lock = NSLock()
    private let ticket: Ticket
    private let language: String
    private let vocab: [String]
    private var task: URLSessionWebSocketTask?
    private var text = ""
    private var finalText: String?
    private var broken = false
    private var answered = false
    private var waiter: CheckedContinuation<String?, Never>?

    /// Called on a background queue with the text so far, whenever it grows.
    public var onText: (@Sendable (String) -> Void)?

    /// How long to wait for the last words. A stream that wrote nothing by now is stalled: don't hold up the upload.
    public var finalWait: TimeInterval { lock.lock(); defer { lock.unlock() }; return text.isEmpty ? 0.8 : 1.5 }

    /// The server greets every connection; without that greeting in this time, the connection is given up.
    static let greetingTimeout: TimeInterval = 2.5

    public var failed: Bool { lock.lock(); defer { lock.unlock() }; return broken }

    public init(ticket: Ticket, language: String, vocab: [String]) {
        self.ticket = ticket; self.language = language; self.vocab = vocab
    }

    public func open(session: URLSession = .shared) {
        // The short-lived key goes in the subprotocol header, as Mistral asks for apps.
        let t = session.webSocketTask(with: ticket.url, protocols: ["realtime", ticket.token])
        lock.lock(); task = t; lock.unlock()
        t.resume()
        send(Self.sessionUpdate(language: language, vocab: vocab, delayMs: ticket.delayMs))
        receive()
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.greetingTimeout) { [weak self] in
            guard let self else { return }
            self.lock.lock(); let silent = !self.answered; self.lock.unlock()
            if silent { self.cancel() }
        }
    }

    public func append(_ samples: [Int16]) {
        guard !samples.isEmpty, !failed else { return }
        // Large backlogs (audio recorded before the connection opened) go in 0.5 s messages.
        var i = 0
        while i < samples.count {
            let j = min(samples.count, i + Wav.rate / 2)
            send(Self.appendMessage(Array(samples[i..<j])))
            i = j
        }
    }

    /// Ends the audio and waits for the final text. Nil if the stream failed or took too long.
    public func end(timeout: TimeInterval) async -> String? {
        if failed { return nil }
        send(Self.endMessage)
        let result: String? = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            lock.lock()
            if let f = finalText { lock.unlock(); c.resume(returning: f); return }
            if broken { lock.unlock(); c.resume(returning: nil); return }
            waiter = c
            lock.unlock()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in self?.resolve(nil, fail: true) }
        }
        cancel()
        return result
    }

    public func cancel() {
        lock.lock(); let t = task; task = nil; lock.unlock()
        t?.cancel(with: .normalClosure, reason: nil)
        resolve(nil, fail: true)
    }

    private func send(_ message: String) {
        lock.lock(); let t = task; lock.unlock()
        t?.send(.string(message)) { [weak self] error in if error != nil { self?.resolve(nil, fail: true) } }
    }

    private func receive() {
        lock.lock(); let t = task; lock.unlock()
        t?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure:
                self.resolve(nil, fail: true)
            case .success(let message):
                self.lock.lock(); self.answered = true; self.lock.unlock()
                var raw = ""
                switch message {
                case .string(let s): raw = s
                case .data(let d): raw = String(decoding: d, as: UTF8.self)
                @unknown default: break
                }
                switch Self.parse(raw) {
                case .delta(let d):
                    self.lock.lock(); self.text += d; let now = self.text; self.lock.unlock()
                    self.onText?(now)
                case .done(let f):
                    self.lock.lock(); let joined = self.text; self.lock.unlock()
                    self.resolve(f.isEmpty ? joined : f, fail: false)
                    return
                case .error:
                    self.resolve(nil, fail: true)
                    return
                case .other: break
                }
                self.receive()
            }
        }
    }

    private func resolve(_ value: String?, fail: Bool) {
        lock.lock()
        if fail { if finalText == nil { broken = true } } else { finalText = value }
        let w = waiter; waiter = nil
        lock.unlock()
        w?.resume(returning: fail ? (finalText) : value)
    }
}

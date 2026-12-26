import Foundation

public struct CloudError: Error, Equatable {
    public enum Kind: Sendable { case noCode, badCode, tooLong, limit, blocked, network, server }
    public let kind: Kind
    public let message: String
    public init(_ kind: Kind, _ message: String) { self.kind = kind; self.message = message }
}

/// Glosay Cloud client: speech-to-text and rewrite through our EU server (which calls Mistral).
/// The Mistral key lives on the server; the phone only holds the person's access code.
/// The person's dictionary: names to spell right, replacements and snippets.
public struct Personal: Sendable {
    public var words: [String] = []
    public var replacements: [(String, String)] = []
    public var snippets: [(String, String)] = []
    public init(words: [String] = [], replacements: [(String, String)] = [], snippets: [(String, String)] = []) {
        self.words = words; self.replacements = replacements; self.snippets = snippets
    }

    /// Names and terms for the speech model to listen for (dictionary words and replacement targets), at most 100.
    public var vocab: [String] {
        guard Shared.speechHints else { return [] }
        var seen = Set<String>()
        return (words + replacements.map { $0.1 })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .compactMap(Personal.hint)
            .filter { !$0.isEmpty && $0.count <= 80 && seen.insert($0.lowercased()).inserted }
            .prefix(100).map { $0 }
    }

    /// A speech hint with digits or symbols ("Achref05") makes the speech model write it whenever it hears
    /// something close ("Achref"), so such entries are hinted by their leading letters, or not at all.
    /// Same rule as hintWords in cloud/lib/dictionary-guard.ts and Dictation.hint on Android.
    public static func hint(_ word: String) -> String? {
        let allowed = CharacterSet.letters.union(.whitespaces).union(CharacterSet(charactersIn: "'’.-"))
        if word.unicodeScalars.allSatisfy({ allowed.contains($0) }) { return word }
        let stem = String(word.prefix { $0.isLetter })
        return stem.count >= 2 ? stem : nil
    }
}

public struct CloudClient: Sendable {
    /// Default until 23 Dec 2026. Phones that saved it move to the new one.
    static let oldServer = "https://glos-topaz.vercel.app/v1"
    public static let defaultServer = "https://glosay.app/v1"

    let base: String
    let code: String
    let session: URLSession

    public init(server: String, code: String, session: URLSession = .shared) {
        var b = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        base = b
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    public func check() async throws -> String {
        let data = try await call("GET", "/me", contentType: nil, body: nil, timeout: 10)
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CloudError(.server, "unexpected response")
        }
        return "\(j["provider"] as? String ?? "?") · \(j["region"] as? String ?? "?")"
    }

    public func transcribe(wav: Data, language: String, vocab: [String] = []) async throws -> String {
        let boundary = "GlosBoundary\(UInt64(Date().timeIntervalSince1970 * 1000))"
        var body = Data()
        func line(_ s: String) { body.append(contentsOf: Array((s + "\r\n").utf8)) }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"")
        line("Content-Type: audio/wav")
        line("")
        body.append(wav)
        line("")
        for (name, value) in Self.languageGuard(language) {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(name)\"")
            line("")
            line(value)
        }
        if Languages.known.contains(language) {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"language\"")
            line("")
            line(language)
        }
        if !vocab.isEmpty {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"vocab\"")
            line("")
            line(vocab.joined(separator: "\n"))
        }
        line("--\(boundary)--")
        let data = try await call("POST", "/audio/transcriptions",
                                  contentType: "multipart/form-data; boundary=\(boundary)", body: body, timeout: 30)
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CloudError(.server, "unexpected response")
        }
        return (j["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A voice message or recording shared to Glosay: the plain transcript and a readable version
    /// (`clean`, nil when the server skipped or couldn't do it). The language is always detected.
    public struct SharedTranscript: Sendable, Equatable {
        public let text: String
        public let clean: String?
        public let language: String?
        /// The recording was longer than the words left: the text stops at the limit.
        public var truncated: Bool = false
        public var best: String { clean?.isEmpty == false ? clean! : text }
    }

    public func transcribeShared(audio: Data, fileName: String, mimeType: String, vocab: [String] = []) async throws -> SharedTranscript {
        let boundary = "GlosBoundary\(UInt64(Date().timeIntervalSince1970 * 1000))"
        var body = Data()
        func line(_ s: String) { body.append(contentsOf: Array((s + "\r\n").utf8)) }
        func field(_ name: String, _ value: String) {
            line("--\(boundary)"); line("Content-Disposition: form-data; name=\"\(name)\""); line(""); line(value)
        }
        field("source", "shared")
        let safeName = fileName.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName.isEmpty ? "audio" : safeName)\"")
        line("Content-Type: \(mimeType.isEmpty ? "application/octet-stream" : mimeType)")
        line("")
        body.append(audio)
        line("")
        if !vocab.isEmpty { field("vocab", vocab.joined(separator: "\n")) }
        line("--\(boundary)--")
        let data = try await call("POST", "/audio/transcriptions", contentType: "multipart/form-data; boundary=\(boundary)", body: body, timeout: 70)
        return try Self.parseShared(data)
    }

    /// A public link to an audio or video file (Dropbox, Google Drive, a podcast .mp3…). The server lets
    /// Mistral download it, so there is no 4 MB limit. YouTube, TikTok and the like come back as server error 422.
    public func transcribeSharedLink(_ url: String, vocab: [String] = []) async throws -> SharedTranscript {
        let boundary = "GlosBoundary\(UInt64(Date().timeIntervalSince1970 * 1000))"
        var body = Data()
        func line(_ s: String) { body.append(contentsOf: Array((s + "\r\n").utf8)) }
        var fields = [("source", "shared"), ("url", url)]
        if !vocab.isEmpty { fields.append(("vocab", vocab.joined(separator: "\n"))) }
        for (name, value) in fields {
            line("--\(boundary)"); line("Content-Disposition: form-data; name=\"\(name)\""); line(""); line(value)
        }
        line("--\(boundary)--")
        // Long recordings take a while: the server may need up to 5 minutes.
        let data = try await call("POST", "/audio/transcriptions", contentType: "multipart/form-data; boundary=\(boundary)", body: body, timeout: 310)
        return try Self.parseShared(data)
    }

    /// Translates a shared message's text into `language` ("pl", "de", …).
    public func translateShared(_ text: String, to language: String) async throws -> String {
        let boundary = "GlosBoundary\(UInt64(Date().timeIntervalSince1970 * 1000))"
        var body = Data()
        func line(_ s: String) { body.append(contentsOf: Array((s + "\r\n").utf8)) }
        for (name, value) in [("source", "shared"), ("translate", language), ("text", text)] {
            line("--\(boundary)"); line("Content-Disposition: form-data; name=\"\(name)\""); line(""); line(value)
        }
        line("--\(boundary)--")
        let data = try await call("POST", "/audio/transcriptions", contentType: "multipart/form-data; boundary=\(boundary)", body: body, timeout: 70)
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let t = j["translation"] as? String else {
            throw CloudError(.server, "unexpected response")
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseShared(_ data: Data) throws -> SharedTranscript {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let text = j["text"] as? String else {
            throw CloudError(.server, "unexpected response")
        }
        let clean = (j["clean"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SharedTranscript(text: text.trimmingCharacters(in: .whitespacesAndNewlines), clean: clean, language: j["language"] as? String,
                                truncated: j["truncated"] as? Bool ?? false)
    }

    public func chat(system: String, user: String) async throws -> String {
        let payload: [String: Any] = [
            "temperature": 0.1,
            "stream": false,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await call("POST", "/chat/completions", contentType: "application/json; charset=utf-8", body: body, timeout: 15)
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = j["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw CloudError(.server, "unexpected response")
        }
        return message["content"] as? String ?? ""
    }

    /// Transcribe, clean, then (optionally) rewrite in the app's style. Rewrite failures fall back to the plain text.
    public func dictate(wav: Data, language: String, style: TextRules.Style, rewrite: Bool,
                        tone: TextRules.Tone? = nil, personal: Personal = Personal()) async throws -> String {
        let raw = try await transcribe(wav: wav, language: language, vocab: personal.vocab)
        if let snippet = TextRules.matchSnippet(raw, personal.snippets) { return snippet }
        let base = TextRules.basic(raw)
        var text = base
        // One or two words ("ok", "thanks") need no AI pass; skipping it saves a full round trip.
        if rewrite, TextRules.wordCount(base) > 2 {
            do {
                let prompt = TextRules.systemPrompt(style, tone: tone, words: personal.words, languages: Shared.spokenLanguages)
                text = TextRules.acceptRewrite(base: base, reply: try await chat(system: prompt, user: base))
            } catch let e as CloudError where e.kind == .badCode || e.kind == .blocked {
                throw e
            } catch {
                text = base
            }
        }
        return TextRules.spokenSymbols(TextRules.applyReplacements(text, personal.replacements))
    }

    /// Opens the connection and wakes the server functions while the person is still speaking,
    /// so the real requests don't pay for TLS setup or a cold start. Results are ignored.
    public func warm() async {
        guard base.hasPrefix("https://") || base.hasPrefix("http://"), let url = URL(string: base + "/dictate") else { return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        req.httpMethod = "GET"
        // With the sign-in token, the server also checks it now instead of during the dictation.
        if !code.isEmpty { req.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization") }
        _ = try? await session.data(for: req)
    }

    /// One request instead of two: the server transcribes and rewrites in a single round trip.
    /// `prefix` is the text of pieces already transcribed during live dictation.
    /// Falls back to `dictate` on servers that don't have /dictate yet.
    public func dictateFast(wav: Data, language: String, style: TextRules.Style, rewrite: Bool,
                            tone: TextRules.Tone? = nil, personal: Personal = Personal(), prefix: String = "") async throws -> String {
        let system = rewrite ? TextRules.systemPrompt(style, tone: tone, words: personal.words, languages: Shared.spokenLanguages) : nil
        guard let r = try await dictateRequest(wav: wav, language: language, system: system, vocab: personal.vocab, prefix: prefix) else {
            let rest = try await dictate(wav: wav, language: language, style: style, rewrite: rewrite, tone: tone, personal: personal)
            return prefix.isEmpty ? rest : prefix + " " + rest
        }
        return Self.finish(raw: r.text, rewritten: r.rewrite, personal: personal)
    }

    /// Streaming dictation: the words are already known; the server only rewrites them and counts them.
    public func finishText(_ raw: String, language: String, style: TextRules.Style, rewrite: Bool,
                           tone: TextRules.Tone? = nil, personal: Personal = Personal()) async throws -> String {
        // Short messages: the streamed words already have punctuation, so the safe cleanup on the phone is
        // enough and nothing waits for the AI. The server still counts the words, in the background.
        if TextRules.wordCount(raw) < TextRules.instantWords {
            Task.detached(priority: .utility) { [self] in
                _ = try? await self.dictateRequest(wav: Data(), language: language, system: nil, vocab: [], prefix: "", text: raw)
            }
            return Self.finish(raw: raw, rewritten: nil, personal: personal)
        }
        let system = rewrite ? TextRules.systemPrompt(style, tone: tone, words: personal.words, languages: Shared.spokenLanguages) : nil
        guard let r = try await dictateRequest(wav: Data(), language: language, system: system, vocab: [], prefix: "", text: raw) else {
            return Self.finish(raw: raw, rewritten: nil, personal: personal)
        }
        return Self.finish(raw: r.text, rewritten: r.rewrite, personal: personal)
    }

    /// A key for streaming straight to Mistral while the person speaks, or nil when streaming is off
    /// or unavailable (the app then uses the normal dictation).
    /// The key works for several dictations until it expires; `fresh` asks for a new one after a failed connection.
    public func realtimeTicket(fresh: Bool = false) async -> RealtimeStream.Ticket? {
        let cache = RealtimeStream.TicketCache.shared, key = base + "|" + code
        if !fresh, let t = cache.get(key) { return t }
        guard let data = try? await call("GET", "/realtime", contentType: nil, body: nil, timeout: 4) else { return nil }
        let t = RealtimeStream.Ticket.parse(data)
        cache.set(key, t)
        return t
    }

    /// Live dictation: transcribes one finished piece, without the rewrite.
    public func transcribePiece(wav: Data, language: String, personal: Personal = Personal()) async throws -> String {
        if let r = try await dictateRequest(wav: wav, language: language, system: nil, vocab: personal.vocab, prefix: "") { return r.text }
        return try await transcribe(wav: wav, language: language, vocab: personal.vocab)
    }

    /// Automatic language (no language sent): the person's languages and main language, so the server can
    /// catch a wrong guess (Polish written as Hindi or Portuguese) and transcribe once more in the main language.
    static func languageGuard(_ language: String) -> [(String, String)] {
        guard !Languages.known.contains(language) else { return [] }
        return [("languages", Shared.spokenLanguages.joined(separator: ",")), ("hint", Shared.captionLanguage)]
    }

    /// POST /dictate. Returns nil when the server doesn't have it (404/405).
    func dictateRequest(wav: Data, language: String, system: String?, vocab: [String], prefix: String, text: String? = nil) async throws -> (text: String, rewrite: String?)? {
        let boundary = "GlosBoundary\(UInt64(Date().timeIntervalSince1970 * 1000))"
        var body = Data()
        func line(_ s: String) { body.append(contentsOf: Array((s + "\r\n").utf8)) }
        func field(_ name: String, _ value: String) {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(name)\"")
            line("")
            line(value)
        }
        if let text {
            field("text", text)
        } else {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"")
            line("Content-Type: audio/wav")
            line("")
            body.append(wav)
            line("")
        }
        if Languages.known.contains(language) { field("language", language) }
        for (name, value) in Self.languageGuard(language) { field(name, value) }
        if let system { field("system", system) }
        if !vocab.isEmpty { field("vocab", vocab.joined(separator: "\n")) }
        if !prefix.isEmpty { field("prefix", prefix) }
        line("--\(boundary)--")
        let data: Data
        do {
            // Background word counts (short streamed messages) don't replace the timing of the dictation itself.
            data = try await call("POST", "/dictate", contentType: "multipart/form-data; boundary=\(boundary)", body: body, timeout: 40,
                                  recordTiming: text == nil || system != nil)
        } catch let e as CloudError where e.kind == .server && (e.message.hasSuffix("404") || e.message.hasSuffix("405")) {
            return nil
        }
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CloudError(.server, "unexpected response")
        }
        return ((j["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), j["rewrite"] as? String)
    }

    /// Snippets first, then safe cleanup, then the AI rewrite if it passes the guard, then replacements.
    static func finish(raw: String, rewritten: String?, personal: Personal) -> String {
        if let snippet = TextRules.matchSnippet(raw, personal.snippets) { return snippet }
        let base = TextRules.basic(raw)
        var text = base
        if let r = rewritten, !base.isEmpty { text = TextRules.acceptRewrite(base: base, reply: r) }
        return TextRules.spokenSymbols(TextRules.applyReplacements(text, personal.replacements))
    }

    /// A recording refused before transcribing: about `estimate` words, `left` words left in the plan.
    public static func shortfall(_ data: Data) -> (estimate: Int, left: Int)? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let e = (j["estimate"] as? NSNumber)?.intValue, let l = (j["left"] as? NSNumber)?.intValue else { return nil }
        return (e, l)
    }

    /// Parses `CloudError.message` of a refused recording ("estimate=1200 left=300").
    public static func shortfall(message: String) -> (estimate: Int, left: Int)? {
        let n = message.split(separator: " ").compactMap { $0.split(separator: "=").last.flatMap { Int($0) } }
        return message.hasPrefix("estimate=") && n.count == 2 ? (n[0], n[1]) : nil
    }

    /// The end of a suspension from a 403 "account blocked" answer: "" when it has no end, nil when the 403 is something else.
    static func blockedUntil(_ data: Data) -> String? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], j["error"] as? String == "account blocked" else { return nil }
        return j["until"] as? String ?? ""
    }

    /// What a blocked person reads.
    public static func blockedText(until: String = Shared.blockedUntil) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let end = iso.date(from: until) else {
            return L("Twoje konto jest zablokowane. Szczegóły na stronie konta.", "Your account is blocked. See your account page for details.")
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: uiLanguage)
        f.setLocalizedDateFormatFromTemplate("dMMMMjmm")
        let date = f.string(from: end)
        return L("Twoje konto jest zawieszone do \(date). Szczegóły na stronie konta.", "Your account is suspended until \(date). See your account page for details.")
    }

    public static func error(forStatus status: Int) -> CloudError {
        switch status {
        case 401: return CloudError(.badCode, "invalid access code")
        case 413: return CloudError(.tooLong, "recording too long")
        case 429: return CloudError(.limit, "limit reached")
        default: return CloudError(.server, "server error \(status)")
        }
    }

    private func call(_ method: String, _ path: String, contentType: String?, body: Data?, timeout: TimeInterval, recordTiming: Bool = false) async throws -> Data {
        if code.isEmpty { throw CloudError(.noCode, "no access code") }
        guard base.hasPrefix("https://") || base.hasPrefix("http://"), let url = URL(string: base + path) else {
            throw CloudError(.network, "bad server address")
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType { req.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        req.httpBody = body
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: req)
        } catch {
            throw CloudError(.network, error.localizedDescription)
        }
        let (data, response) = result
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if status == 429, let s = Self.shortfall(data) { throw CloudError(.limit, "estimate=\(s.estimate) left=\(s.left)") }
            if status == 403, let until = Self.blockedUntil(data) {
                Shared.blockedUntil = until // the keyboard and the app share it, so either can show the date
                throw CloudError(.blocked, until)
            }
            throw Self.error(forStatus: status)
        }
        if path == "/dictate", recordTiming {
            // Where the server spent its time, for the keyboard's "Done" line ("stt;dur=812, rewrite;dur=1043, …").
            Shared.lastServerTiming = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Server-Timing") ?? ""
        }
        return data
    }
}

import Foundation

public struct CloudError: Error, Equatable {
    public enum Kind: Sendable { case noCode, badCode, tooLong, limit, network, server }
    public let kind: Kind
    public let message: String
    public init(_ kind: Kind, _ message: String) { self.kind = kind; self.message = message }
}

/// Głos Cloud client: speech-to-text and rewrite through our EU server (which calls Mistral).
/// The Mistral key lives on the server; the phone only holds the person's access code.
public struct CloudClient: Sendable {
    public static let defaultServer = "https://glos-topaz.vercel.app/v1"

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

    public func transcribe(wav: Data, language: String) async throws -> String {
        let boundary = "GlosBoundary\(UInt64(Date().timeIntervalSince1970 * 1000))"
        var body = Data()
        func line(_ s: String) { body.append(contentsOf: Array((s + "\r\n").utf8)) }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"")
        line("Content-Type: audio/wav")
        line("")
        body.append(wav)
        line("")
        if language == "pl" || language == "en" {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"language\"")
            line("")
            line(language)
        }
        line("--\(boundary)--")
        let data = try await call("POST", "/audio/transcriptions",
                                  contentType: "multipart/form-data; boundary=\(boundary)", body: body, timeout: 30)
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CloudError(.server, "unexpected response")
        }
        return (j["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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
    public func dictate(wav: Data, language: String, style: TextRules.Style, rewrite: Bool) async throws -> String {
        let base = TextRules.basic(try await transcribe(wav: wav, language: language))
        guard rewrite, !base.isEmpty else { return base }
        do {
            return TextRules.acceptRewrite(base: base, reply: try await chat(system: TextRules.systemPrompt(style), user: base))
        } catch let e as CloudError where e.kind == .badCode {
            throw e
        } catch {
            return base
        }
    }

    public static func error(forStatus status: Int) -> CloudError {
        switch status {
        case 401: return CloudError(.badCode, "invalid access code")
        case 413: return CloudError(.tooLong, "recording too long")
        case 429: return CloudError(.limit, "limit reached")
        default: return CloudError(.server, "server error \(status)")
        }
    }

    private func call(_ method: String, _ path: String, contentType: String?, body: Data?, timeout: TimeInterval) async throws -> Data {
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
        guard (200..<300).contains(status) else { throw Self.error(forStatus: status) }
        return data
    }
}

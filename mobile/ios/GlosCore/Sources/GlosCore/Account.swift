import Foundation

public struct AuthError: Error, Equatable {
    public enum Kind: Sendable { case wrongLogin, exists, confirmEmail, badCode, notConfigured, network, other }
    public let kind: Kind
    public init(_ kind: Kind) { self.kind = kind }
}

/// Głos account (Supabase), over plain HTTPS. Tokens live in the App Group so the keyboard session can use them.
public final class Account: @unchecked Sendable {
    public static let shared = Account()
    private let d = Shared.defaults
    private let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public var signedIn: Bool { !(d.string(forKey: "acc_refresh") ?? "").isEmpty }
    public var email: String { d.string(forKey: "acc_email") ?? "" }
    public var ready: Bool { signedIn || !Shared.code.isEmpty }

    private var site: String {
        var s = Shared.server
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix("/v1") { s.removeLast(3) }
        return s
    }

    /// The website login page; Google / Apple / email all end with glos://auth#access_token=…
    public func webLoginURL(provider: String? = nil) -> URL? {
        var s = site + "/login.html?return=glos%3A%2F%2Fauth"
        if let provider { s += "&provider=\(provider)" }
        return URL(string: s)
    }

    public var accountPageURL: URL? { URL(string: site + "/account.html") }

    // ---- config ----
    private func config() async throws -> (url: String, anon: String) {
        if let u = d.string(forKey: "sb_url"), let a = d.string(forKey: "sb_anon"), !u.isEmpty, !a.isEmpty { return (u, a) }
        let (data, _) = try await get(URL(string: Shared.server + "/config")!, headers: [:])
        let j = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let u = j["supabaseUrl"] as? String, let a = j["supabaseAnonKey"] as? String else { throw AuthError(.notConfigured) }
        d.set(u, forKey: "sb_url"); d.set(a, forKey: "sb_anon")
        return (u, a)
    }

    // ---- sign in ----
    public func signIn(email: String, password: String) async throws {
        let (status, j) = try await auth("token?grant_type=password", ["email": email, "password": password])
        if status == 400 || status == 401 { throw AuthError(.wrongLogin) }
        guard (200..<300).contains(status) else { throw AuthError(.other) }
        store(j)
    }

    public func signUp(email: String, password: String) async throws {
        let (status, j) = try await auth("signup", ["email": email, "password": password])
        if status == 400 || status == 422 { throw AuthError(.exists) }
        guard (200..<300).contains(status) else { throw AuthError(.other) }
        guard j["access_token"] != nil else { throw AuthError(.confirmEmail) }
        store(j)
    }

    public func sendCode(email: String) async throws {
        let (status, _) = try await auth("otp", ["email": email, "create_user": true])
        guard (200..<300).contains(status) else { throw AuthError(.other) }
    }

    public func verifyCode(email: String, code: String) async throws {
        let (status, j) = try await auth("verify", ["type": "email", "email": email, "token": code])
        guard (200..<300).contains(status) else { throw AuthError(.badCode) }
        store(j)
    }

    /// Handles glos://auth#access_token=…&refresh_token=…&expires_in=…
    public func handle(url: URL) async {
        guard url.scheme == "glos", url.host == "auth", let frag = url.fragment else { return }
        var m: [String: String] = [:]
        for kv in frag.split(separator: "&") {
            let p = kv.split(separator: "=", maxSplits: 1).map(String.init)
            if p.count == 2 { m[p[0]] = p[1].removingPercentEncoding ?? p[1] }
        }
        guard let access = m["access_token"], let refresh = m["refresh_token"] else { return }
        d.set(access, forKey: "acc_access"); d.set(refresh, forKey: "acc_refresh")
        d.set(Date().timeIntervalSince1970 + (Double(m["expires_in"] ?? "") ?? 3600), forKey: "acc_exp")
        do {
            let cfg = try await config()
            let (data, resp) = try await get(URL(string: cfg.url + "/auth/v1/user")!, headers: ["apikey": cfg.anon, "Authorization": "Bearer \(access)"])
            if (resp as? HTTPURLResponse)?.statusCode == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                d.set(j["email"] as? String ?? "", forKey: "acc_email")
            }
        } catch {}
    }

    public func signOut() {
        for k in ["acc_access", "acc_refresh", "acc_exp", "acc_email"] { d.removeObject(forKey: k) }
    }

    /// Token for Głos Cloud: the account token (refreshed when needed), otherwise the beta access code.
    public func bearer() async throws -> String {
        guard signedIn else { return Shared.code }
        if Date().timeIntervalSince1970 > d.double(forKey: "acc_exp") - 60 { try await refresh() }
        return d.string(forKey: "acc_access") ?? ""
    }

    private func refresh() async throws {
        let (status, j) = try await auth("token?grant_type=refresh_token", ["refresh_token": d.string(forKey: "acc_refresh") ?? ""])
        if (400..<500).contains(status) { signOut(); throw AuthError(.wrongLogin) }
        guard (200..<300).contains(status) else { throw AuthError(.network) }
        store(j)
    }

    private func store(_ j: [String: Any]) {
        guard let a = j["access_token"] as? String, let r = j["refresh_token"] as? String else { return }
        d.set(a, forKey: "acc_access"); d.set(r, forKey: "acc_refresh")
        d.set(Date().timeIntervalSince1970 + ((j["expires_in"] as? Double) ?? 3600), forKey: "acc_exp")
        if let u = j["user"] as? [String: Any] { d.set(u["email"] as? String ?? "", forKey: "acc_email") }
    }

    // ---- sync ----
    /// Merges the cloud dictionary with the local one (union) and saves it locally; pulls or pushes styles.
    public func sync(store: Store = .shared) async throws {
        guard signedIn else { return }
        let token = try await bearer()
        let (u, a) = try await config()
        let h = ["apikey": a, "Authorization": "Bearer \(token)"]
        let (data, _) = try await get(URL(string: u + "/rest/v1/dictionary?select=kind,source,target")!, headers: h)
        let remote = ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []).compactMap { r -> Entry? in
            guard let k = Entry.Kind(rawValue: r["kind"] as? String ?? ""), let s = r["source"] as? String else { return nil }
            return Entry(kind: k, source: s, target: r["target"] as? String ?? "")
        }
        let remoteIds = Set(remote.map(\.id))
        let push = store.entries.filter { !remoteIds.contains($0.id) }
        if !push.isEmpty {
            let body = try JSONSerialization.data(withJSONObject: push.map { ["kind": $0.kind.rawValue, "source": $0.source, "target": $0.target] })
            _ = try await send("POST", URL(string: u + "/rest/v1/dictionary?on_conflict=user_id,kind,source")!, body: body,
                               headers: h.merging(["Prefer": "resolution=merge-duplicates"]) { $1 })
        }
        store.setEntries(remote + push)

        let (sd, _) = try await get(URL(string: u + "/rest/v1/settings?select=data")!, headers: h)
        if let rows = try? JSONSerialization.jsonObject(with: sd) as? [[String: Any]], let cloud = rows.first?["data"] as? [String: Any], !cloud.isEmpty {
            if let l = cloud["language"] as? String { Shared.language = l }
            if let r = cloud["rewrite"] as? Bool { Shared.rewrite = r }
            if let t = cloud["tones"] as? [String: String] { for (k, v) in t { Shared.setTone(k, v) } }
        } else {
            try await pushSettings()
        }
    }

    public func pushSettings() async throws {
        guard signedIn else { return }
        let token = try await bearer()
        let (u, a) = try await config()
        let row: [String: Any] = ["data": ["language": Shared.language, "rewrite": Shared.rewrite,
                                           "tones": ["chat": Shared.tone("chat"), "email": Shared.tone("email"), "other": Shared.tone("other")]]]
        _ = try await send("POST", URL(string: u + "/rest/v1/settings?on_conflict=user_id")!, body: try JSONSerialization.data(withJSONObject: row),
                           headers: ["apikey": a, "Authorization": "Bearer \(token)", "Prefer": "resolution=merge-duplicates"])
    }

    public func deleteRemote(_ e: Entry) async {
        guard signedIn, let token = try? await bearer(), let cfg = try? await config() else { return }
        let (u, a) = (cfg.url, cfg.anon)
        var c = URLComponents(string: u + "/rest/v1/dictionary")!
        c.queryItems = [URLQueryItem(name: "kind", value: "eq.\(e.kind.rawValue)"), URLQueryItem(name: "source", value: "eq.\(e.source)")]
        _ = try? await send("DELETE", c.url!, body: nil, headers: ["apikey": a, "Authorization": "Bearer \(token)"])
    }

    // ---- http ----
    private func auth(_ path: String, _ body: [String: Any]) async throws -> (Int, [String: Any]) {
        let (u, a) = try await config()
        let (data, resp) = try await send("POST", URL(string: u + "/auth/v1/" + path)!, body: try JSONSerialization.data(withJSONObject: body), headers: ["apikey": a])
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
    }

    private func get(_ url: URL, headers: [String: String]) async throws -> (Data, URLResponse) {
        try await send("GET", url, body: nil, headers: headers)
    }

    private func send(_ method: String, _ url: URL, body: Data?, headers: [String: String]) async throws -> (Data, URLResponse) {
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.httpMethod = method
        headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        if let body { r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        do { return try await session.data(for: r) } catch { throw AuthError(.network) }
    }
}

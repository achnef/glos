import Foundation

public struct AuthError: Error, Equatable {
    public enum Kind: Sendable { case wrongLogin, exists, confirmEmail, badCode, notConfigured, network, other }
    public let kind: Kind
    public init(_ kind: Kind) { self.kind = kind }
}

/// The person's own details. All optional; empty clears a field.
public struct Profile: Sendable, Equatable {
    public var firstName: String
    public var lastName: String
    /// YYYY-MM-DD or empty.
    public var birthday: String
    public init(firstName: String = "", lastName: String = "", birthday: String = "") {
        self.firstName = firstName; self.lastName = lastName; self.birthday = birthday
    }
    public var fullName: String {
        [firstName, lastName].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

public enum ProfileError: Error, Sendable { case badBirthday, tooYoung, other }

/// Glosay account (Firebase sign-in through Glosay Cloud), over plain HTTPS. Tokens live in the App Group so the keyboard session can use them.
public final class Account: @unchecked Sendable {
    public static let shared = Account()
    private let d = Shared.defaults
    private let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public var signedIn: Bool { !(d.string(forKey: "acc_refresh") ?? "").isEmpty }
    public var email: String { d.string(forKey: "acc_email") ?? "" }
    /// First and last name if the person gave them, for the account screen.
    public var name: String { d.string(forKey: "acc_name") ?? "" }
    private func keepName(_ p: Profile) { d.set(p.fullName, forKey: "acc_name") }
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

    /// The last answer from /me, so the button doesn't flicker. The admin page checks the role again itself.
    public var isAdmin: Bool { signedIn && d.bool(forKey: "acc_admin") }
    public var adminPageURL: URL? { URL(string: site + "/admin.html") }

    public var accountPageURL: URL? { URL(string: site + "/account.html") }
    /// A part of the account page: "contact" or "account" (password, data download).
    public func accountPageURL(part: String) -> URL? { URL(string: site + "/account.html#" + part) }
    /// Opens the account page with the deletion question.
    public var deleteAccountURL: URL? { URL(string: site + "/account.html#delete") }

    /// Glosay Cloud base (…/v1). Sign-in and sync go through it; it talks to Firebase.
    private var api: String {
        var s = Shared.server
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    // ---- sign in ----
    public func signIn(email: String, password: String) async throws {
        let (status, j) = try await auth("password", ["email": email, "password": password])
        if status == 400 || status == 401 { throw AuthError(.wrongLogin) }
        guard (200..<300).contains(status) else { throw AuthError(.other) }
        store(j)
    }

    public func signUp(email: String, password: String) async throws {
        let (status, j) = try await auth("signup", ["email": email, "password": password])
        if status == 422 { throw AuthError(.exists) }
        guard (200..<300).contains(status) else { throw AuthError(.other) }
        guard j["access_token"] != nil else { throw AuthError(.confirmEmail) }
        store(j)
    }

    /// Native Sign in with Apple: the identity token from Apple plus the raw nonce whose SHA-256 was sent with the request.
    public func signInWithApple(idToken: String, nonce: String) async throws {
        let (status, j) = try await auth("apple", ["id_token": idToken, "nonce": nonce])
        guard (200..<300).contains(status) else { throw AuthError(status == 503 ? .notConfigured : .other) }
        store(j)
    }

    /// Emails a sign-in link. Once it is tapped (on any device), `verifyCode` finishes signing in here.
    public func sendCode(email: String) async throws {
        let (status, j) = try await auth("link", ["email": email, "lang": uiLanguage])
        guard (200..<300).contains(status), let sid = j["sid"] as? String else { throw AuthError(.other) }
        d.set(sid, forKey: "acc_link")
    }

    /// Throws `.badCode` while the link hasn't been tapped yet.
    public func verifyCode(email: String, code: String = "") async throws {
        guard let sid = d.string(forKey: "acc_link"), !sid.isEmpty else { throw AuthError(.badCode) }
        let (status, j) = try await auth("verify", ["sid": sid])
        if status == 404 { throw AuthError(.badCode) }
        d.removeObject(forKey: "acc_link")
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
            let (data, resp) = try await get(URL(string: api + "/me")!, headers: ["Authorization": "Bearer \(access)"])
            if (resp as? HTTPURLResponse)?.statusCode == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let acc = j["account"] as? [String: Any] {
                d.set(acc["email"] as? String ?? "", forKey: "acc_email")
            }
        } catch {}
    }

    public func signOut() {
        for k in ["acc_access", "acc_refresh", "acc_exp", "acc_email", "acc_link", "acc_admin", "acc_name"] { d.removeObject(forKey: k) }
    }

    /// Token for Glosay Cloud: the account token (refreshed when needed), otherwise the beta access code.
    public func bearer() async throws -> String {
        guard signedIn else { return Shared.code }
        if Date().timeIntervalSince1970 > d.double(forKey: "acc_exp") - 60 { try await refresh() }
        return d.string(forKey: "acc_access") ?? ""
    }

    private func refresh() async throws {
        let (status, j) = try await auth("refresh", ["refresh_token": d.string(forKey: "acc_refresh") ?? ""])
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

    // ---- your details ----
    public func profile() async throws -> Profile {
        let token = try await bearer()
        let (data, resp) = try await get(URL(string: api + "/account")!, headers: ["Authorization": "Bearer \(token)"])
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let p = j["profile"] as? [String: Any] else { throw AuthError(.network) }
        let found = Profile(firstName: p["firstName"] as? String ?? "", lastName: p["lastName"] as? String ?? "", birthday: p["birthday"] as? String ?? "")
        keepName(found)
        return found
    }

    /// Throws `ProfileError` when the server refuses the details.
    public func saveProfile(_ p: Profile) async throws {
        let token = try await bearer()
        let body = try JSONSerialization.data(withJSONObject: ["firstName": p.firstName, "lastName": p.lastName, "birthday": p.birthday])
        let (data, resp) = try await send("PUT", URL(string: api + "/account")!, body: body, headers: ["Authorization": "Bearer \(token)"])
        if (resp as? HTTPURLResponse)?.statusCode == 200 { keepName(p); return }
        switch (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String {
        case "bad birthday": throw ProfileError.badBirthday
        case "too young": throw ProfileError.tooYoung
        default: throw ProfileError.other
        }
    }

    // ---- plan ----
    /// Plan and words used (works with a beta code too).
    public func planInfo() async throws -> PlanInfo {
        let token = try await bearer()
        let (data, resp) = try await get(URL(string: api + "/me")!, headers: ["Authorization": "Bearer \(token)"])
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let info = PlanInfo.parse(data) else { throw AuthError(.network) }
        d.set(info.admin, forKey: "acc_admin")
        return info
    }

    /// RevenueCat key for buying Plus in the app; nil while paid plans are off.
    public func storeKey() async -> String? {
        guard let url = URL(string: api + "/config"), let (data, _) = try? await get(url, headers: [:]) else { return nil }
        return PlanInfo.storeKey(fromConfig: data)
    }

    public var termsURL: URL? { URL(string: site + "/terms.html") }
    public var privacyURL: URL? { URL(string: site + "/privacy.html") }

    // ---- sync ----
    /// Merges the cloud dictionary with the local one (union) and saves it locally; pulls or pushes styles.
    public func sync(store: Store = .shared) async throws {
        guard signedIn else { return }
        let token = try await bearer()
        let h = ["Authorization": "Bearer \(token)"]
        let (data, _) = try await get(URL(string: api + "/dictionary")!, headers: h)
        let remote = ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []).compactMap { r -> Entry? in
            guard let k = Entry.Kind(rawValue: r["kind"] as? String ?? ""), let s = r["source"] as? String else { return nil }
            return Entry(kind: k, source: s, target: r["target"] as? String ?? "")
        }
        let remoteIds = Set(remote.map(\.id))
        let push = store.entries.filter { !remoteIds.contains($0.id) }
        if !push.isEmpty {
            let body = try JSONSerialization.data(withJSONObject: push.map { ["kind": $0.kind.rawValue, "source": $0.source, "target": $0.target] })
            _ = try await send("POST", URL(string: api + "/dictionary")!, body: body, headers: h)
        }
        store.setEntries(remote + push)

        let (sd, _) = try await get(URL(string: api + "/settings")!, headers: h)
        if let obj = try? JSONSerialization.jsonObject(with: sd) as? [String: Any], let cloud = obj["data"] as? [String: Any], !cloud.isEmpty {
            if let l = cloud["language"] as? String { Shared.language = l }
            if let r = cloud["rewrite"] as? Bool { Shared.rewrite = r }
            if let t = cloud["tones"] as? [String: String] { for (k, v) in t { Shared.setTone(k, v) } }
            // Languages you speak: accounts saved before these synced get this phone's list.
            if let langs = cloud["spoken"] as? [String] {
                let known = langs.filter { Languages.known.contains($0) }
                if !known.isEmpty { Shared.spokenLanguages = known }
            } else {
                try await pushSettings()
            }
        } else {
            try await pushSettings()
        }
        try? await syncNotes(store: store)
    }

    /// Merges Scratchpad notes with the cloud: the latest edit of each note wins on every device.
    public func syncNotes(store: Store = .shared) async throws {
        guard signedIn else { return }
        let token = try await bearer()
        let h = ["Authorization": "Bearer \(token)"]
        let (data, resp) = try await get(URL(string: api + "/notes")!, headers: h)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
        let remote = ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []).compactMap(Note.init(json:))
        let result = Note.merge(local: store.allNotes, remote: remote)
        if !result.push.isEmpty {
            let body = try JSONSerialization.data(withJSONObject: result.push.map(\.json))
            _ = try await send("POST", URL(string: api + "/notes")!, body: body, headers: h)
        }
        // Keep any edit made while this was running.
        store.setAllNotes(Note.merge(local: store.allNotes, remote: result.all).all)
    }

    public func pushSettings() async throws {
        guard signedIn else { return }
        let token = try await bearer()
        let row: [String: Any] = ["data": ["language": Shared.language, "rewrite": Shared.rewrite, "spoken": Shared.spokenLanguages,
                                           "tones": ["chat": Shared.tone("chat"), "email": Shared.tone("email"), "other": Shared.tone("other")]]]
        _ = try await send("POST", URL(string: api + "/settings")!, body: try JSONSerialization.data(withJSONObject: row),
                           headers: ["Authorization": "Bearer \(token)"])
    }

    public func deleteRemote(_ e: Entry) async {
        guard signedIn, let token = try? await bearer() else { return }
        var c = URLComponents(string: api + "/dictionary")!
        c.queryItems = [URLQueryItem(name: "kind", value: e.kind.rawValue), URLQueryItem(name: "source", value: e.source)]
        _ = try? await send("DELETE", c.url!, body: nil, headers: ["Authorization": "Bearer \(token)"])
    }

    // ---- http ----
    private func auth(_ path: String, _ body: [String: Any]) async throws -> (Int, [String: Any]) {
        let (data, resp) = try await send("POST", URL(string: api + "/auth/" + path)!, body: try JSONSerialization.data(withJSONObject: body), headers: [:])
        if (resp as? HTTPURLResponse)?.statusCode == 503 { throw AuthError(.notConfigured) }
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

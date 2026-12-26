import Foundation

/// Settings and messages shared between the Glosay app and the Glosay keyboard (App Group).
public enum Shared {
    public static let group = "group.app.glos"
    public static let defaults: UserDefaults = UserDefaults(suiteName: group) ?? .standard

    enum Key {
        static let server = "server", code = "code", language = "lang", rewrite = "rewrite"
        static let heartbeat = "heartbeat", level = "level", style = "style"
        static let result = "result", resultId = "resultId", error = "error", words = "words"
    }

    public static var server: String {
        get { let s = defaults.string(forKey: Key.server) ?? ""; return s.isEmpty || s == CloudClient.oldServer ? CloudClient.defaultServer : s }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.server) }
    }
    public static var code: String {
        get { defaults.string(forKey: Key.code) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.code) }
    }
    /// "auto" (recommended: learns the main language) or one language code to force it.
    public static var language: String {
        get { defaults.string(forKey: Key.language) ?? "auto" }
        set { defaults.set(newValue, forKey: Key.language) }
    }
    /// The languages the person speaks, in order of preference (chosen once, at setup).
    public static var spokenLanguages: [String] {
        get { (defaults.stringArray(forKey: "spokenLangs") ?? ["pl", "en"]).filter { Languages.known.contains($0) } }
        set { defaults.set(newValue, forKey: "spokenLangs") }
    }
    /// Languages of the last dictations, so "auto" learns the main one.
    public static var recentLanguages: [String] {
        get { defaults.stringArray(forKey: "recentLangs") ?? [] }
        set { defaults.set(newValue, forKey: "recentLangs") }
    }
    /// What the speech model is told: a forced language, or "" to let it detect (auto with several languages).
    public static var speechLanguage: String {
        Languages.forModel(setting: language, spoken: spokenLanguages)
    }
    /// The best guess of the language being spoken, for the on-device live caption, which needs one.
    public static var captionLanguage: String {
        Languages.hint(setting: language, spoken: spokenLanguages, recent: recentLanguages)
    }
    /// Call with every finished dictation so "auto" keeps learning.
    public static func noteDictated(_ text: String) {
        guard language == "auto" else { return }
        recentLanguages = Languages.record(Languages.detect(text, among: spokenLanguages), into: recentLanguages)
    }
    /// End of a suspension from the last "account blocked" answer (ISO), or "" when it has no end.
    public static var blockedUntil: String {
        get { defaults.string(forKey: "blockedUntil") ?? "" }
        set { defaults.set(newValue, forKey: "blockedUntil") }
    }
    public static var rewrite: Bool {
        get { defaults.object(forKey: Key.rewrite) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.rewrite) }
    }
    /// Tone per app type ("chat", "email", "other"): "formal", "casual" or "very_casual".
    public static func tone(_ category: String) -> String {
        defaults.string(forKey: "tone_" + category) ?? (category == "email" ? "formal" : "casual")
    }
    public static func setTone(_ category: String, _ value: String) { defaults.set(value, forKey: "tone_" + category) }
    public static func toneFor(_ style: TextRules.Style) -> TextRules.Tone? {
        let key: String
        switch style {
        case .chat: key = "chat"
        case .email: key = "email"
        case .default: key = "other"
        default: return nil
        }
        return TextRules.Tone(rawValue: tone(key))
    }

    /// How long the iPhone keeps the microphone ready without dictation, in minutes (default 60).
    /// 0 means "until I turn it off".
    public static var sessionMinutes: Int {
        get { defaults.object(forKey: "session_minutes") == nil ? 60 : defaults.integer(forKey: "session_minutes") }
        set { defaults.set(newValue, forKey: "session_minutes") }
    }

    /// Live dictation: text of the pieces transcribed so far while the person is still speaking.
    public static var partial: String {
        get { defaults.string(forKey: "partial") ?? "" }
        set { defaults.set(newValue, forKey: "partial") }
    }

    /// Live dictation: true when no word-by-word preview is running (no on-device recognition for the
    /// language, or permission missing), so the keyboard can say the text comes at the end instead of staying blank.
    public static var noLivePreview: Bool {
        get { defaults.bool(forKey: "noLivePreview") }
        set { defaults.set(newValue, forKey: "noLivePreview") }
    }

    /// Send the dictionary to speech recognition as hints (Mistral calls this experimental outside English;
    /// switch off to compare). The dictionary still fixes spelling in the clean-up either way.
    public static var speechHints: Bool {
        get { defaults.object(forKey: "speech_hints") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "speech_hints") }
    }
    /// The server's Server-Timing header from the last dictation.
    public static var lastServerTiming: String {
        get { defaults.string(forKey: "last_server_timing") ?? "" }
        set { defaults.set(newValue, forKey: "last_server_timing") }
    }
    /// How long the last dictation waited for the live (streamed) words after release, in milliseconds.
    public static var lastLiveWaitMs: Int {
        get { defaults.integer(forKey: "last_live_wait_ms") }
        set { defaults.set(newValue, forKey: "last_live_wait_ms") }
    }
    /// Release-to-text time of the last dictation, in milliseconds (shown on the keyboard; 0 = unknown).
    public static var lastLatencyMs: Int {
        get { defaults.integer(forKey: "last_latency_ms") }
        set { defaults.set(newValue, forKey: "last_latency_ms") }
    }

    public static var saveHistory: Bool {
        get { defaults.object(forKey: "save_history") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "save_history") }
    }

    public static var wordsTotal: Int {
        get { defaults.integer(forKey: Key.words) }
        set { defaults.set(newValue, forKey: Key.words) }
    }

    // Session: the app writes a heartbeat while it can listen; the keyboard checks it.
    public static var heartbeat: Double {
        get { defaults.double(forKey: Key.heartbeat) }
        set { defaults.set(newValue, forKey: Key.heartbeat) }
    }
    public static var sessionAlive: Bool { Date().timeIntervalSince1970 - heartbeat < 3.5 }

    public static var level: Double {
        get { defaults.double(forKey: Key.level) }
        set { defaults.set(newValue, forKey: Key.level) }
    }
    public static var style: TextRules.Style {
        get { TextRules.Style(rawValue: defaults.string(forKey: Key.style) ?? "") ?? .default }
        set { defaults.set(newValue.rawValue, forKey: Key.style) }
    }

    /// The last dictation result. `resultId` grows by one each time, so the keyboard inserts each result once.
    public static var resultId: Int { defaults.integer(forKey: Key.resultId) }

    /// The keyboard went away mid-dictation (screen off, app switch): the app's next result after this
    /// id is kept for the keyboard to offer when it comes back. -1 when nothing is waiting.
    public static var keepResultAfterId: Int {
        get { defaults.object(forKey: "keep_result_after_id") as? Int ?? -1 }
        set { defaults.set(newValue, forKey: "keep_result_after_id") }
    }
    /// A finished dictation that the keyboard could not insert yet, and when it was kept.
    public static var pendingText: String {
        get { defaults.string(forKey: "pending_text") ?? "" }
        set { defaults.set(newValue, forKey: "pending_text"); defaults.set(Date().timeIntervalSince1970, forKey: "pending_at") }
    }
    public static var pendingAt: Double { defaults.double(forKey: "pending_at") }
    public static var result: String { defaults.string(forKey: Key.result) ?? "" }
    public static var error: String { defaults.string(forKey: Key.error) ?? "" }

    public static func publish(result: String, error: String) {
        defaults.set(result, forKey: Key.result)
        defaults.set(error, forKey: Key.error)
        defaults.set(resultId + 1, forKey: Key.resultId)
    }
}

/// Cross-process signals between the app and the keyboard (Darwin notifications carry no data).
public enum DarwinBus {
    public static let start = "app.glos.start"
    public static let stop = "app.glos.stop"
    public static let cancel = "app.glos.cancel"
    public static let done = "app.glos.done"
    /// The keyboard opened: a good moment to warm the connection.
    public static let warm = "app.glos.warm"
    /// Live dictation: new partial text is in `Shared.partial`.
    public static let partial = "app.glos.partial"
    /// End the dictation session (from the Lock Screen / Dynamic Island).
    public static let endSession = "app.glos.endSession"

    private final class Token {}
    private static let token = Token()
    private static var handlers: [String: () -> Void] = [:]

    public static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }

    /// Calls `handler` on the main queue whenever `name` is posted by any process.
    public static func observe(_ name: String, _ handler: @escaping () -> Void) {
        let first = handlers[name] == nil
        handlers[name] = handler
        guard first else { return }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(token).toOpaque(),
            { _, _, cfName, _, _ in
                guard let raw = cfName?.rawValue else { return }
                let n = raw as String
                DispatchQueue.main.async { DarwinBus.handlers[n]?() }
            },
            name as CFString, nil, .deliverImmediately)
    }
}

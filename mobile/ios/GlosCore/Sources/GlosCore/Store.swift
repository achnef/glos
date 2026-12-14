import Foundation

public struct HistoryItem: Codable, Identifiable, Equatable, Sendable {
    public var id: Double { ts }
    public let ts: Double
    public let app: String
    public let text: String
    public let words: Int
    public let ms: Int
    public init(ts: Double, app: String, text: String, words: Int, ms: Int) {
        self.ts = ts; self.app = app; self.text = text; self.words = words; self.ms = ms
    }
}

public struct Entry: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case word, replace, snippet }
    public var id: String { kind.rawValue + "|" + source.lowercased() }
    public let kind: Kind
    public let source: String
    public let target: String
    public init(kind: Kind, source: String, target: String = "") { self.kind = kind; self.source = source; self.target = target }
}

public struct Stats: Equatable, Sendable {
    public let weekWords: Int
    public let savedMinutes: Int
    public let wpm: Int
    public let streak: Int
    public let days: [Int] // 7 values, last = today
}

public enum StatsCalc {
    public static func compute(_ items: [HistoryItem], now: Date = Date(), calendar: Calendar = .current) -> Stats {
        let today = calendar.startOfDay(for: now)
        var days = [Int](repeating: 0, count: 7)
        var week = 0, words = 0, ms = 0
        var saved = 0.0
        var active = Set<Date>()
        for h in items {
            let d = calendar.startOfDay(for: Date(timeIntervalSince1970: h.ts))
            active.insert(d)
            let ago = calendar.dateComponents([.day], from: d, to: today).day ?? 99
            if (0...6).contains(ago) { days[6 - ago] += h.words; week += h.words }
            saved += max(0, Double(h.words) / 40 * 60_000 - Double(h.ms))
            words += h.words; ms += h.ms
        }
        var streak = 0
        var cursor = active.contains(today) ? today : calendar.date(byAdding: .day, value: -1, to: today)!
        while active.contains(cursor) { streak += 1; cursor = calendar.date(byAdding: .day, value: -1, to: cursor)! }
        let wpm = ms > 0 ? Int(Double(words) / (Double(ms) / 60_000)) : 0
        return Stats(weekWords: week, savedMinutes: Int(saved / 60_000), wpm: wpm, streak: streak, days: days)
    }
}

/// A Scratchpad note. `deleted` notes are kept as markers so a deletion syncs to every device.
public struct Note: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var text: String
    public var updated: Double
    public var deleted: Bool

    public init(id: String = UUID().uuidString, text: String = "", updated: Double = Date().timeIntervalSince1970, deleted: Bool = false) {
        self.id = id; self.text = text; self.updated = updated; self.deleted = deleted
    }

    public init?(json j: [String: Any]) {
        guard let id = j["id"] as? String, !id.isEmpty, let u = (j["updated"] as? NSNumber)?.doubleValue else { return nil }
        self.init(id: id, text: j["text"] as? String ?? "", updated: u, deleted: j["deleted"] as? Bool ?? false)
    }

    public var json: [String: Any] { ["id": id, "text": text, "updated": updated, "deleted": deleted] }

    /// First line, for the list.
    public var title: String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return line
    }

    /// Joins two sets of notes: for each note the latest edit wins. Also returns the local notes the other side lacks or has older.
    public static func merge(local: [Note], remote: [Note]) -> (all: [Note], push: [Note]) {
        var byId: [String: Note] = [:]
        for n in remote { if let o = byId[n.id], o.updated >= n.updated { continue }; byId[n.id] = n }
        let remoteById = byId
        var push: [Note] = []
        for n in local {
            if let r = remoteById[n.id], r.updated >= n.updated { continue }
            byId[n.id] = n
            push.append(n)
        }
        return (byId.values.sorted { $0.updated > $1.updated }, push)
    }
}

/// History and dictionary, shared by the app and the keyboard through the App Group. Nothing leaves the phone except synced dictionary entries.
public final class Store: @unchecked Sendable {
    public static let shared = Store()
    private let dir: URL
    private let lock = NSLock()

    public init(directory: URL? = nil) {
        dir = directory
            ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Shared.group)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func load<T: Decodable>(_ name: String, as: T.Type) -> T? {
        lock.lock(); defer { lock.unlock() }
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    private func save<T: Encodable>(_ name: String, _ value: T) {
        lock.lock(); defer { lock.unlock() }
        if let d = try? JSONEncoder().encode(value) { try? d.write(to: dir.appendingPathComponent(name), options: .atomic) }
    }

    public var history: [HistoryItem] { (load("history.json", as: [HistoryItem].self) ?? []).sorted { $0.ts > $1.ts } }
    public func addHistory(_ item: HistoryItem) { save("history.json", Array(([item] + history).prefix(1000))) }
    public func deleteHistory(_ ts: Double) { save("history.json", history.filter { $0.ts != ts }) }
    public func clearHistory() { save("history.json", [HistoryItem]()) }

    public var entries: [Entry] { load("dictionary.json", as: [Entry].self) ?? [] }
    public func setEntries(_ list: [Entry]) {
        var seen = Set<String>()
        save("dictionary.json", list.filter { seen.insert($0.id).inserted })
    }

    /// Notes to show, newest first.
    public var notes: [Note] { allNotes.filter { !$0.deleted } }
    /// Every note including deletion markers (for sync).
    public var allNotes: [Note] { (load("notes.json", as: [Note].self) ?? []).sorted { $0.updated > $1.updated } }
    public func setAllNotes(_ list: [Note]) { save("notes.json", list) }
    public func saveNote(_ note: Note) {
        var n = note
        n.updated = Date().timeIntervalSince1970
        setAllNotes([n] + allNotes.filter { $0.id != n.id })
    }
    public func deleteNote(_ id: String) {
        setAllNotes([Note(id: id, text: "", deleted: true)] + allNotes.filter { $0.id != id })
    }

    public var personal: Personal {
        let e = entries
        return Personal(
            words: e.filter { $0.kind == .word }.map(\.source),
            replacements: e.filter { $0.kind == .replace }.map { ($0.source, $0.target) },
            snippets: e.filter { $0.kind == .snippet }.map { ($0.source, $0.target) })
    }
}

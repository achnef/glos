import Foundation

/// Translations of the app's English text into the other UI languages (generated table in UITextData.swift).
/// Text with parts filled in at runtime ("3 of 5 words") is matched against entries with {0}, {1}… in them.
public enum UIText {
    /// Every language the app's text comes in.
    public static let languages: Set<String> = ["pl", "en", "uk", "cs", "sk", "de", "es", "fr", "it", "pt", "nl"]

    private struct Table {
        var columns: [String: Int] = [:]
        var exact: [String: [String]] = [:]
        var templates: [(NSRegularExpression, [Int], [String])] = []
    }

    private static let placeholder = try! NSRegularExpression(pattern: #"\{(\d)\}"#)

    private static func unescape(_ s: Substring) -> String {
        guard s.contains("\\") else { return String(s) }
        var out = ""
        var it = s.makeIterator()
        while let c = it.next() {
            guard c == "\\", let n = it.next() else { out.append(c); continue }
            switch n { case "n": out.append("\n"); case "t": out.append("\t"); default: out.append(n) }
        }
        return out
    }

    private static let table: Table = {
        var t = Table()
        var lines = UITextData.tsv.split(separator: "\n", omittingEmptySubsequences: true)[...]
        guard let header = lines.popFirst() else { return t }
        for (i, code) in header.split(separator: "\t").enumerated() where i > 0 { t.columns[String(code)] = i - 1 }
        for line in lines {
            let cells = line.split(separator: "\t", omittingEmptySubsequences: false).map(UIText.unescape)
            guard cells.count > 1 else { continue }
            let en = cells[0], rest = Array(cells.dropFirst())
            t.exact[en] = rest
            let ns = en as NSString
            let marks = UIText.placeholder.matches(in: en, range: NSRange(location: 0, length: ns.length))
            guard !marks.isEmpty else { continue }
            var pattern = "^", order: [Int] = [], last = 0
            for m in marks {
                pattern += NSRegularExpression.escapedPattern(for: ns.substring(with: NSRange(location: last, length: m.range.location - last))) + "(.*?)"
                order.append(Int(ns.substring(with: m.range(at: 1))) ?? 0)
                last = m.range.location + m.range.length
            }
            pattern += NSRegularExpression.escapedPattern(for: ns.substring(from: last)) + "$"
            if let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) { t.templates.append((re, order, rest)) }
        }
        return t
    }()

    /// The text in `lang`, or the English text when there is no translation.
    public static func translate(_ en: String, to lang: String) -> String {
        guard let col = table.columns[lang] else { return en }
        if let row = table.exact[en], col < row.count { return row[col] }
        let ns = en as NSString
        for (re, order, row) in table.templates where col < row.count {
            guard let m = re.firstMatch(in: en, range: NSRange(location: 0, length: ns.length)) else { continue }
            var out = row[col]
            for (i, n) in order.enumerated() { out = out.replacingOccurrences(of: "{\(n)}", with: ns.substring(with: m.range(at: i + 1))) }
            return out
        }
        return en
    }
}

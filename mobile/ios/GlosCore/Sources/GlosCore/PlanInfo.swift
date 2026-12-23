import Foundation

/// The account's plan and words used, from GET /v1/me. Only counts, never what was said.
public struct PlanInfo: Sendable, Equatable {
    public var accountId: String?
    /// beta, code, trial, free, plus, team
    public var plan: String
    /// full, slow (no live text), paused
    public var phase: String
    public var words: Int
    /// Allowance shown to the person; nil = no limit (free beta).
    public var limit: Int?
    /// week, month, trial
    public var period: String
    public var resets: Date?
    public var warn: Bool
    /// Paid plans are switched on (after the beta).
    public var billing: Bool
    /// May open the admin page.
    public var admin = false

    public var isPaid: Bool { plan == "plus" || plan == "team" }

    public static func parse(_ data: Data) -> PlanInfo? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let u = j["usage"] as? [String: Any] ?? [:]
        let acc = j["account"] as? [String: Any]
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let resets = (u["resets"] as? String).flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        return PlanInfo(
            accountId: acc?["id"] as? String,
            plan: u["plan"] as? String ?? acc?["plan"] as? String ?? "free",
            phase: u["phase"] as? String ?? "full",
            words: (u["words"] as? NSNumber)?.intValue ?? 0,
            limit: (u["limit"] as? NSNumber)?.intValue,
            period: u["period"] as? String ?? "week",
            resets: resets,
            warn: u["warn"] as? Bool ?? false,
            billing: j["billing"] as? Bool ?? false,
            admin: j["admin"] as? Bool ?? false
        )
    }

    /// Public RevenueCat key for iPhone from GET /v1/config, or nil when buying in the app is off.
    public static func storeKey(fromConfig data: Data) -> String? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              j["billing"] as? Bool == true,
              let rc = j["revenuecat"] as? [String: Any],
              let k = rc["ios"] as? String, !k.isEmpty else { return nil }
        return k
    }
}

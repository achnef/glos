package app.glos

import org.json.JSONObject
import java.time.Instant

/** The account's plan and words used, from GET /v1/me. Only counts, never what was said. */
data class PlanInfo(
    val accountId: String?,
    /** beta, code, trial, free, plus, team */
    val plan: String,
    /** full, slow (no live text), paused */
    val phase: String,
    val words: Int,
    /** Allowance shown to the person; null = no limit (free beta). */
    val limit: Int?,
    /** week, month, trial */
    val period: String,
    val resets: Instant?,
    val warn: Boolean,
    /** Paid plans are switched on (after the beta). */
    val billing: Boolean,
    /** May open the admin page. */
    val admin: Boolean = false,
) {
    val isPaid: Boolean get() = plan == "plus" || plan == "team"

    companion object {
        fun parse(body: String): PlanInfo? = try {
            val j = JSONObject(body)
            val u = j.optJSONObject("usage") ?: JSONObject()
            val acc = j.optJSONObject("account")
            PlanInfo(
                accountId = acc?.optString("id")?.takeIf { it.isNotEmpty() },
                plan = u.optString("plan", "").ifEmpty { acc?.optString("plan", "") ?: "" }.ifEmpty { "free" },
                phase = u.optString("phase", "full"),
                words = u.optInt("words", 0),
                limit = if (u.isNull("limit") || !u.has("limit")) null else u.optInt("limit"),
                period = u.optString("period", "week"),
                resets = u.optString("resets", "").takeIf { it.isNotEmpty() }?.let { runCatching { Instant.parse(it) }.getOrNull() },
                warn = u.optBoolean("warn", false),
                billing = j.optBoolean("billing", false),
                admin = j.optBoolean("admin", false),
            )
        } catch (_: Exception) { null }

        /** Public RevenueCat key for Android from GET /v1/config, or null when buying in the app is off. */
        fun storeKey(config: String): String? = try {
            val j = JSONObject(config)
            if (!j.optBoolean("billing", false)) null
            else j.optJSONObject("revenuecat")?.let { if (it.isNull("android")) null else it.optString("android") }?.takeIf { it.isNotEmpty() }
        } catch (_: Exception) { null }
    }
}

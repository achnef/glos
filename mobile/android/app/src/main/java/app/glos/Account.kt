package app.glos

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

class AuthError(val kind: Kind, message: String) : Exception(message) {
    enum class Kind { WRONG_LOGIN, EXISTS, CONFIRM_EMAIL, BAD_CODE, NOT_CONFIGURED, NETWORK, OTHER }
}

/**
 * Głos account (Supabase). Works over plain HTTPS so the app needs no extra libraries.
 * The access token is what the app sends to Głos Cloud; it refreshes itself before it expires.
 * All calls block: use them off the main thread.
 */
class Account(context: Context) {
    private val p = context.applicationContext.getSharedPreferences("glos_account", Context.MODE_PRIVATE)
    private val prefs = Prefs(context)

    val signedIn: Boolean get() = (p.getString("refresh", null) ?: "").isNotEmpty()
    val email: String get() = p.getString("email", "") ?: ""
    val userId: String get() = p.getString("uid", "") ?: ""

    /** True when Głos can dictate: signed in, or a beta access code is set. */
    fun ready(): Boolean = signedIn || prefs.accessCode.isNotBlank()

    // ---- config from Głos Cloud (/v1/config) ----
    private fun config(): Pair<String, String> {
        var url = p.getString("sb_url", "") ?: ""
        var anon = p.getString("sb_anon", "") ?: ""
        if (url.isEmpty() || anon.isEmpty()) {
            val j = JSONObject(http("GET", prefs.serverUrl.trimEnd('/') + "/config", null, emptyMap()).second)
            url = j.optString("supabaseUrl", "").takeIf { it != "null" } ?: ""
            anon = j.optString("supabaseAnonKey", "").takeIf { it != "null" } ?: ""
            if (url.isEmpty() || anon.isEmpty()) throw AuthError(AuthError.Kind.NOT_CONFIGURED, "accounts not configured")
            p.edit().putString("sb_url", url).putString("sb_anon", anon).apply()
        }
        return url to anon
    }

    /** The website login page the app opens for Google / Apple. It sends the session back to glos://auth. */
    fun webLoginUrl(): String {
        val site = prefs.serverUrl.trimEnd('/').removeSuffix("/v1")
        return "$site/login.html?return=" + URLEncoder.encode("glos://auth", "UTF-8")
    }

    // ---- sign in ----
    fun signInPassword(email: String, password: String) {
        val (code, body) = auth("token?grant_type=password", JSONObject().put("email", email).put("password", password))
        if (code == 400 || code == 401) throw AuthError(AuthError.Kind.WRONG_LOGIN, "wrong login")
        if (code !in 200..299) throw AuthError(AuthError.Kind.OTHER, "error $code")
        store(JSONObject(body))
    }

    fun signUp(email: String, password: String) {
        val (code, body) = auth("signup", JSONObject().put("email", email).put("password", password))
        if (code == 422 || code == 400) throw AuthError(AuthError.Kind.EXISTS, "exists")
        if (code !in 200..299) throw AuthError(AuthError.Kind.OTHER, "error $code")
        val j = JSONObject(body)
        if (j.has("access_token")) store(j) else throw AuthError(AuthError.Kind.CONFIRM_EMAIL, "confirm email")
    }

    fun sendCode(email: String) {
        val (code, _) = auth("otp", JSONObject().put("email", email).put("create_user", true))
        if (code !in 200..299) throw AuthError(AuthError.Kind.OTHER, "error $code")
    }

    fun verifyCode(email: String, token: String) {
        val (code, body) = auth("verify", JSONObject().put("type", "email").put("email", email).put("token", token))
        if (code !in 200..299) throw AuthError(AuthError.Kind.BAD_CODE, "bad code")
        store(JSONObject(body))
    }

    /** glos://auth#access_token=…&refresh_token=…&expires_in=… from the website login. */
    fun fromRedirect(fragment: String) {
        val m = fragment.split('&').mapNotNull { kv -> kv.split('=', limit = 2).takeIf { it.size == 2 }?.let { it[0] to java.net.URLDecoder.decode(it[1], "UTF-8") } }.toMap()
        val access = m["access_token"] ?: return
        val refresh = m["refresh_token"] ?: return
        val expires = m["expires_in"]?.toLongOrNull() ?: 3600
        p.edit().putString("access", access).putString("refresh", refresh)
            .putLong("exp", System.currentTimeMillis() + expires * 1000).apply()
        try {
            val (url, anon) = config()
            val (code, body) = http("GET", "$url/auth/v1/user", null, mapOf("apikey" to anon, "Authorization" to "Bearer $access"))
            if (code in 200..299) JSONObject(body).let { p.edit().putString("email", it.optString("email")).putString("uid", it.optString("id")).apply() }
        } catch (_: Exception) {}
    }

    fun signOut() {
        val token = p.getString("access", null)
        p.edit().remove("access").remove("refresh").remove("exp").remove("email").remove("uid").apply()
        if (token != null) try {
            val (url, anon) = config()
            http("POST", "$url/auth/v1/logout", "{}", mapOf("apikey" to anon, "Authorization" to "Bearer $token"))
        } catch (_: Exception) {}
    }

    /** Token for Głos Cloud: a fresh account token when signed in, otherwise the beta access code. */
    fun bearer(): String {
        if (!signedIn) return prefs.accessCode
        val exp = p.getLong("exp", 0)
        if (System.currentTimeMillis() > exp - 60_000) refresh()
        return p.getString("access", "") ?: ""
    }

    fun accessToken(): String? = if (signedIn) bearer() else null

    private fun refresh() {
        val rt = p.getString("refresh", "") ?: return
        val (code, body) = auth("token?grant_type=refresh_token", JSONObject().put("refresh_token", rt))
        if (code in 400..499) { signOut(); throw AuthError(AuthError.Kind.WRONG_LOGIN, "session expired") }
        if (code !in 200..299) throw AuthError(AuthError.Kind.NETWORK, "refresh failed")
        store(JSONObject(body))
    }

    private fun store(j: JSONObject) {
        val user = j.optJSONObject("user")
        p.edit()
            .putString("access", j.getString("access_token"))
            .putString("refresh", j.getString("refresh_token"))
            .putLong("exp", System.currentTimeMillis() + j.optLong("expires_in", 3600) * 1000)
            .putString("email", user?.optString("email") ?: email)
            .putString("uid", user?.optString("id") ?: userId)
            .apply()
    }

    private fun auth(path: String, body: JSONObject): Pair<Int, String> {
        val (url, anon) = config()
        return http("POST", "$url/auth/v1/$path", body.toString(), mapOf("apikey" to anon))
    }

    // ---- sync: dictionary and styles follow the account across devices ----

    /** Pulls the cloud dictionary, pushes local-only entries, and saves the merged result locally. */
    fun sync(data: GlosData) {
        val token = accessToken() ?: return
        val (url, anon) = config()
        val h = mapOf("apikey" to anon, "Authorization" to "Bearer $token")
        val (code, body) = http("GET", "$url/rest/v1/dictionary?select=kind,source,target", null, h)
        if (code !in 200..299) throw AuthError(AuthError.Kind.NETWORK, "sync failed")
        val remote = JSONArray(body).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }
        fun has(kind: String, source: String) = remote.any { it.optString("kind") == kind && it.optString("source").equals(source, true) }

        val push = JSONArray()
        data.words().filter { !has("word", it.word) }.forEach { push.put(JSONObject().put("kind", "word").put("source", it.word).put("target", "")) }
        data.replacements().filter { !has("replace", it.from) }.forEach { push.put(JSONObject().put("kind", "replace").put("source", it.from).put("target", it.to)) }
        data.snippets().filter { !has("snippet", it.trigger) }.forEach { push.put(JSONObject().put("kind", "snippet").put("source", it.trigger).put("target", it.text)) }
        if (push.length() > 0) {
            http("POST", "$url/rest/v1/dictionary?on_conflict=user_id,kind,source", push.toString(), h + mapOf("Prefer" to "resolution=merge-duplicates"))
        }
        val all = remote + (0 until push.length()).map { push.getJSONObject(it) }
        data.setWords(all.filter { it.optString("kind") == "word" }.map { DictWord(it.optString("source")) }.distinctBy { it.word.lowercase() })
        data.setReplacements(all.filter { it.optString("kind") == "replace" }.map { Replacement(it.optString("source"), it.optString("target")) }.distinctBy { it.from.lowercase() })
        data.setSnippets(all.filter { it.optString("kind") == "snippet" }.map { Snippet(it.optString("source"), it.optString("target")) }.distinctBy { it.trigger.lowercase() })

        // Styles and language: the cloud copy wins when it exists, otherwise ours is uploaded.
        val (sc, sb) = http("GET", "$url/rest/v1/settings?select=data", null, h)
        val cloud = if (sc in 200..299) JSONArray(sb).optJSONObject(0)?.optJSONObject("data") else null
        if (cloud != null && cloud.length() > 0) {
            cloud.optString("language").takeIf { it.isNotEmpty() }?.let { prefs.language = it }
            if (cloud.has("rewrite")) prefs.rewrite = cloud.optBoolean("rewrite", true)
            cloud.optJSONObject("tones")?.let { t -> t.keys().forEach { k -> prefs.setTone(k, t.optString(k)) } }
        } else pushSettings()
    }

    fun pushSettings() {
        val token = accessToken() ?: return
        val (url, anon) = config()
        val tones = JSONObject().put("chat", prefs.tone("chat")).put("email", prefs.tone("email")).put("other", prefs.tone("other"))
        val row = JSONObject().put("data", JSONObject().put("language", prefs.language).put("rewrite", prefs.rewrite).put("tones", tones))
        http("POST", "$url/rest/v1/settings?on_conflict=user_id", row.toString(),
            mapOf("apikey" to anon, "Authorization" to "Bearer $token", "Prefer" to "resolution=merge-duplicates"))
    }

    fun deleteRemote(kind: String, source: String) {
        val token = accessToken() ?: return
        val (url, anon) = config()
        val q = "kind=eq.${enc(kind)}&source=eq.${enc(source)}"
        http("DELETE", "$url/rest/v1/dictionary?$q", null, mapOf("apikey" to anon, "Authorization" to "Bearer $token"))
    }

    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

    private fun http(method: String, url: String, body: String?, headers: Map<String, String>): Pair<Int, String> {
        val c = try { URL(url).openConnection() as HttpURLConnection } catch (e: Exception) { throw AuthError(AuthError.Kind.NETWORK, "bad url") }
        try {
            c.requestMethod = method
            c.connectTimeout = 10_000
            c.readTimeout = 15_000
            headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
            if (body != null) {
                val bytes = body.toByteArray(Charsets.UTF_8)
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/json")
                c.setFixedLengthStreamingMode(bytes.size)
                c.outputStream.use { it.write(bytes) }
            }
            val code = c.responseCode
            val text = (if (code in 200..299) c.inputStream else c.errorStream)?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
            return code to text
        } catch (e: IOException) {
            throw AuthError(AuthError.Kind.NETWORK, e.message ?: "network")
        } finally {
            c.disconnect()
        }
    }
}

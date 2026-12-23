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

/** The person's own details. All optional; [birthday] is YYYY-MM-DD or empty. */
data class Profile(val firstName: String = "", val lastName: String = "", val birthday: String = "") {
    val fullName: String get() = listOf(firstName.trim(), lastName.trim()).filter { it.isNotEmpty() }.joinToString(" ")

    /** Why the server refused the details: "bad birthday", "too young" or something else. */
    class Refused(message: String) : Exception(message)
}

/**
 * Glosay account (Firebase sign-in through Glosay Cloud). Works over plain HTTPS so the app needs no extra libraries.
 * The access token is what the app sends to Glosay Cloud; it refreshes itself before it expires.
 * All calls block: use them off the main thread.
 */
class Account(context: Context) {
    private val appContext = context.applicationContext
    private val p = context.applicationContext.getSharedPreferences("glos_account", Context.MODE_PRIVATE)
    private val prefs = Prefs(context)

    companion object {
        /** Opens the website account page; [part] "#delete" goes straight to the deletion question. */
        fun pageIntent(prefs: Prefs, part: String = "", page: String = "account.html"): android.content.Intent =
            android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(prefs.serverUrl.trimEnd('/').removeSuffix("/v1") + "/" + page + part))
    }

    val signedIn: Boolean get() = (p.getString("refresh", null) ?: "").isNotEmpty()
    /** First and last name if the person gave them, for the account screen. */
    val name: String get() = p.getString("name", "") ?: ""
    val email: String get() = p.getString("email", "") ?: ""
    /** The last answer from /me, so the button doesn't flicker. The admin page checks the role again itself. */
    val isAdmin: Boolean get() = signedIn && p.getBoolean("admin", false)
    val userId: String get() = p.getString("uid", "") ?: ""

    /** True when Glosay can dictate: signed in, or a beta access code is set. */
    fun ready(): Boolean = signedIn || prefs.accessCode.isNotBlank()

    /** Glosay Cloud base, e.g. https://glosay.app/v1. Sign-in and sync go through it (it talks to Firebase). */
    private fun api(): String = prefs.serverUrl.trimEnd('/')

    /** Google's web client id for the native Google sheet (from /v1/config), or null when not set up. */
    fun googleClientId(): String? {
        p.getString("google_client", null)?.takeIf { it.isNotEmpty() }?.let { return it }
        val (code, body) = http("GET", "${api()}/config", null, emptyMap())
        if (code !in 200..299) return null
        val id = JSONObject(body).optString("googleClientId", "").takeIf { it.isNotEmpty() && it != "null" } ?: return null
        p.edit().putString("google_client", id).apply()
        return id
    }

    /** Signs in with a Google ID token from the native sheet (exchanged for a Glosay session by Glosay Cloud). */
    fun signInGoogle(idToken: String) {
        val (code, body) = auth("google", JSONObject().put("id_token", idToken))
        if (code !in 200..299) throw AuthError(AuthError.Kind.OTHER, "google $code")
        store(JSONObject(body))
    }

    /** The website login page the app opens for Google / Apple. It sends the session back to glos://auth. */
    fun webLoginUrl(): String {
        val site = prefs.serverUrl.trimEnd('/').removeSuffix("/v1")
        return "$site/login.html?return=" + URLEncoder.encode("glos://auth", "UTF-8")
    }

    // ---- sign in ----
    fun signInPassword(email: String, password: String) {
        val (code, body) = auth("password", JSONObject().put("email", email).put("password", password))
        if (code == 400 || code == 401) throw AuthError(AuthError.Kind.WRONG_LOGIN, "wrong login")
        if (code !in 200..299) throw AuthError(AuthError.Kind.OTHER, "error $code")
        store(JSONObject(body))
    }

    fun signUp(email: String, password: String) {
        val (code, body) = auth("signup", JSONObject().put("email", email).put("password", password))
        if (code == 422) throw AuthError(AuthError.Kind.EXISTS, "exists")
        if (code == 400) throw AuthError(AuthError.Kind.OTHER, JSONObject(body).optString("error", "error"))
        if (code !in 200..299) throw AuthError(AuthError.Kind.OTHER, "error $code")
        val j = JSONObject(body)
        if (j.has("access_token")) store(j) else throw AuthError(AuthError.Kind.CONFIRM_EMAIL, "confirm email")
    }

    /** Emails a sign-in link. Once it is tapped (on any device), [verifyCode] finishes signing in here. */
    fun sendCode(email: String) {
        val (code, body) = auth("link", JSONObject().put("email", email).put("lang", UIText.language(appContext)))
        if (code !in 200..299) throw AuthError(AuthError.Kind.OTHER, "error $code")
        p.edit().putString("link_sid", JSONObject(body).optString("sid")).apply()
    }

    /** Throws BAD_CODE while the link hasn't been tapped yet. The token argument is unused (kept for the UI). */
    @Suppress("UNUSED_PARAMETER")
    fun verifyCode(email: String, token: String = "") {
        val sid = p.getString("link_sid", "") ?: ""
        if (sid.isEmpty()) throw AuthError(AuthError.Kind.BAD_CODE, "no link")
        val (code, body) = auth("verify", JSONObject().put("sid", sid))
        if (code == 404) throw AuthError(AuthError.Kind.BAD_CODE, "not yet")
        if (code !in 200..299) { p.edit().remove("link_sid").apply(); throw AuthError(AuthError.Kind.BAD_CODE, "expired") }
        p.edit().remove("link_sid").apply()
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
            val (code, body) = http("GET", "${api()}/me", null, mapOf("Authorization" to "Bearer $access"))
            if (code in 200..299) JSONObject(body).optJSONObject("account")?.let { p.edit().putString("email", it.optString("email")).putString("uid", it.optString("id")).apply() }
        } catch (_: Exception) {}
    }

    fun signOut() {
        p.edit().remove("access").remove("refresh").remove("exp").remove("email").remove("uid").remove("link_sid").remove("admin").remove("name").apply()
    }

    /** Token for Glosay Cloud: a fresh account token when signed in, otherwise the beta access code. */
    fun bearer(): String {
        if (!signedIn) return prefs.accessCode
        val exp = p.getLong("exp", 0)
        if (System.currentTimeMillis() > exp - 60_000) refresh()
        return p.getString("access", "") ?: ""
    }

    fun accessToken(): String? = if (signedIn) bearer() else null

    private fun refresh() {
        val rt = p.getString("refresh", "") ?: return
        val (code, body) = auth("refresh", JSONObject().put("refresh_token", rt))
        if (code in 400..499) { signOut(); throw AuthError(AuthError.Kind.WRONG_LOGIN, "session expired") }
        if (code !in 200..299) throw AuthError(AuthError.Kind.NETWORK, "refresh failed")
        store(JSONObject(body))
    }

    private fun store(j: JSONObject) {
        val user = j.optJSONObject("user")
        if (j.optString("access_token").isEmpty()) throw AuthError(AuthError.Kind.OTHER, "no session")
        p.edit()
            .putString("access", j.getString("access_token"))
            .putString("refresh", j.getString("refresh_token"))
            .putLong("exp", System.currentTimeMillis() + j.optLong("expires_in", 3600) * 1000)
            .putString("email", user?.optString("email") ?: email)
            .putString("uid", user?.optString("id") ?: userId)
            .apply()
    }

    private fun auth(action: String, body: JSONObject): Pair<Int, String> {
        val (code, text) = http("POST", "${api()}/auth/$action", body.toString(), emptyMap())
        if (code == 503) throw AuthError(AuthError.Kind.NOT_CONFIGURED, "accounts not configured")
        return code to text
    }

    // ---- sync: dictionary and styles follow the account across devices ----

    /** Pulls the cloud dictionary, pushes local-only entries, and saves the merged result locally. */
    fun sync(data: GlosData) {
        val token = accessToken() ?: return
        val h = mapOf("Authorization" to "Bearer $token")
        val (code, body) = http("GET", "${api()}/dictionary", null, h)
        if (code !in 200..299) throw AuthError(AuthError.Kind.NETWORK, "sync failed")
        val remote = JSONArray(body).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }
        fun has(kind: String, source: String) = remote.any { it.optString("kind") == kind && it.optString("source").equals(source, true) }

        val push = JSONArray()
        data.words().filter { !has("word", it.word) }.forEach { push.put(JSONObject().put("kind", "word").put("source", it.word).put("target", "")) }
        data.replacements().filter { !has("replace", it.from) }.forEach { push.put(JSONObject().put("kind", "replace").put("source", it.from).put("target", it.to)) }
        data.snippets().filter { !has("snippet", it.trigger) }.forEach { push.put(JSONObject().put("kind", "snippet").put("source", it.trigger).put("target", it.text)) }
        if (push.length() > 0) {
            http("POST", "${api()}/dictionary", push.toString(), h)
        }
        val all = remote + (0 until push.length()).map { push.getJSONObject(it) }
        data.setWords(all.filter { it.optString("kind") == "word" }.map { DictWord(it.optString("source")) }.distinctBy { it.word.lowercase() })
        data.setReplacements(all.filter { it.optString("kind") == "replace" }.map { Replacement(it.optString("source"), it.optString("target")) }.distinctBy { it.from.lowercase() })
        data.setSnippets(all.filter { it.optString("kind") == "snippet" }.map { Snippet(it.optString("source"), it.optString("target")) }.distinctBy { it.trigger.lowercase() })

        // Styles and language: the cloud copy wins when it exists, otherwise ours is uploaded.
        val (sc, sb) = http("GET", "${api()}/settings", null, h)
        val cloud = if (sc in 200..299) JSONObject(sb).optJSONObject("data") else null
        if (cloud != null && cloud.length() > 0) {
            cloud.optString("language").takeIf { it.isNotEmpty() }?.let { prefs.language = it }
            if (cloud.has("rewrite")) prefs.rewrite = cloud.optBoolean("rewrite", true)
            cloud.optJSONObject("tones")?.let { t -> t.keys().forEach { k -> prefs.setTone(k, t.optString(k)) } }
            // Languages you speak: accounts saved before these synced get this phone's list.
            val spoken = cloud.optJSONArray("spoken")
            if (spoken == null) pushSettings()
            else (0 until spoken.length()).map { spoken.optString(it) }.filter { it in Languages.KNOWN }.takeIf { it.isNotEmpty() }?.let { prefs.spokenLanguages = it }
        } else pushSettings()
        try { syncNotes(data) } catch (_: Exception) {}
    }

    /** Merges Scratchpad notes with the cloud: the latest edit of each note wins on every device. */
    fun syncNotes(data: GlosData) {
        val token = accessToken() ?: return
        val h = mapOf("Authorization" to "Bearer $token")
        val (code, body) = http("GET", "${api()}/notes", null, h)
        if (code !in 200..299) return
        val remote = JSONArray(body).let { a -> (0 until a.length()).mapNotNull { Note.fromJson(a.getJSONObject(it)) } }
        val (all, push) = Note.merge(data.allNotes(), remote)
        if (push.isNotEmpty()) http("POST", "${api()}/notes", JSONArray().apply { push.forEach { put(it.toJson()) } }.toString(), h)
        // Keep any edit made while this was running.
        data.setAllNotes(Note.merge(data.allNotes(), all).first)
    }

    fun pushSettings() {
        val token = accessToken() ?: return
        val tones = JSONObject().put("chat", prefs.tone("chat")).put("email", prefs.tone("email")).put("other", prefs.tone("other"))
        val row = JSONObject().put("data", JSONObject().put("language", prefs.language).put("rewrite", prefs.rewrite).put("spoken", JSONArray(prefs.spokenLanguages)).put("tones", tones))
        http("POST", "${api()}/settings", row.toString(), mapOf("Authorization" to "Bearer $token"))
    }

    fun deleteRemote(kind: String, source: String) {
        val token = accessToken() ?: return
        http("DELETE", "${api()}/dictionary?kind=${enc(kind)}&source=${enc(source)}", null, mapOf("Authorization" to "Bearer $token"))
    }

    // ---- your details ----
    fun profile(): Profile {
        val token = accessToken() ?: throw AuthError(AuthError.Kind.WRONG_LOGIN, "signed out")
        val (code, body) = http("GET", "${api()}/account", null, mapOf("Authorization" to "Bearer $token"))
        val j = if (code == 200) JSONObject(body).optJSONObject("profile") else null
        if (j == null) throw AuthError(AuthError.Kind.NETWORK, "profile $code")
        return Profile(j.optString("firstName"), j.optString("lastName"), j.optString("birthday")).also { p.edit().putString("name", it.fullName).apply() }
    }

    /** Throws [Profile.Refused] when the server doesn't accept the details. */
    fun saveProfile(v: Profile) {
        val token = accessToken() ?: throw AuthError(AuthError.Kind.WRONG_LOGIN, "signed out")
        val row = JSONObject().put("firstName", v.firstName).put("lastName", v.lastName).put("birthday", v.birthday)
        val (code, body) = http("PUT", "${api()}/account", row.toString(), mapOf("Authorization" to "Bearer $token"))
        if (code != 200) throw Profile.Refused(runCatching { JSONObject(body).optString("error") }.getOrDefault("error $code"))
        p.edit().putString("name", v.fullName).apply()
    }

    /** Plan and words used (works with a beta code too). Call off the main thread. */
    fun planInfo(): PlanInfo? {
        val token = try { bearer() } catch (_: Exception) { return null }
        if (token.isBlank()) return null
        val (code, body) = try { http("GET", "${api()}/me", null, mapOf("Authorization" to "Bearer $token")) } catch (_: AuthError) { return null }
        return if (code == 200) PlanInfo.parse(body)?.also { p.edit().putBoolean("admin", it.admin).apply() } else null
    }

    /** RevenueCat key for buying Plus in the app; null while paid plans are off. */
    fun storeKey(): String? {
        val (code, body) = try { http("GET", "${api()}/config", null, emptyMap()) } catch (_: AuthError) { return null }
        return if (code == 200) PlanInfo.storeKey(body) else null
    }

    fun site(): String = prefs.serverUrl.trimEnd('/').removeSuffix("/v1")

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

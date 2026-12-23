package app.glos

import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

class CloudError(val kind: Kind, message: String) : Exception(message) {
    enum class Kind { NO_CODE, BAD_CODE, TOO_LONG, LIMIT, BLOCKED, NETWORK, SERVER }

    companion object {
        /** The end of a suspension from a 403 "account blocked" answer: "" when it has no end, null when the 403 is something else. */
        fun blockedUntil(body: String): String? = try {
            val j = JSONObject(body)
            if (j.optString("error") != "account blocked") null else if (j.isNull("until")) "" else j.optString("until")
        } catch (e: org.json.JSONException) { null }

        /** What a blocked person reads. [e]'s message is the end of the suspension (ISO, UTC) or empty. */
        fun blockedText(context: android.content.Context, e: CloudError): String {
            val until = try {
                java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", java.util.Locale.US)
                    .apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }.parse(e.message.orEmpty())
            } catch (_: java.text.ParseException) { null }
                ?: return UIText.pick(context, "Twoje konto jest zablokowane. Szczegóły na stronie konta.", "Your account is blocked. See your account page for details.")
            val date = android.text.format.DateUtils.formatDateTime(context, until.time,
                android.text.format.DateUtils.FORMAT_SHOW_DATE or android.text.format.DateUtils.FORMAT_SHOW_TIME)
            return UIText.pick(context, "Twoje konto jest zawieszone do $date. Szczegóły na stronie konta.", "Your account is suspended until $date. See your account page for details.")
        }
    }
}

/**
 * Glosay Cloud client: speech-to-text and rewrite through our EU server (which calls Mistral).
 * The Mistral key lives on the server; the phone only holds the person's access code.
 */
/**
 * [spoken] and [hint] are the person's languages and main language. In automatic language (no language sent)
 * they let the server catch a wrong guess (Polish written as Hindi or Portuguese) and transcribe again.
 */
class CloudClient(baseUrl: String, private val code: String, private val spoken: List<String> = emptyList(), private val hint: String = "") {
    private val base = baseUrl.trim().trimEnd('/')

    fun check(): String {
        val body = call("GET", "/me", null, null, 10_000)
        val j = try {
            JSONObject(body)
        } catch (e: org.json.JSONException) {
            throw CloudError(CloudError.Kind.SERVER, "unexpected response")
        }
        return j.optString("provider", "?") + " · " + j.optString("region", "?")
    }

    fun transcribe(wav: ByteArray, language: String, vocab: List<String> = emptyList()): String {
        val form = Multipart().file("file", "audio.wav", "audio/wav", wav)
        if (language in Languages.KNOWN) form.field("language", language)
        else if (spoken.isNotEmpty()) form.field("languages", spoken.joinToString(",")).field("hint", hint)
        if (vocab.isNotEmpty()) form.field("vocab", vocab.joinToString("\n"))
        val ct = form.contentType
        return parseTranscript(call("POST", "/audio/transcriptions", ct, form.build(), 30_000))
    }

    /** A voice message or recording shared to Glosay: plain transcript and a readable version ([clean], null when skipped). */
    data class SharedTranscript(val text: String, val clean: String?, val language: String?, val truncated: Boolean = false) {
        val best: String get() = clean?.takeIf { it.isNotBlank() } ?: text
    }

    /** The language is always detected: the speaker is usually someone else. */
    fun transcribeShared(audio: ByteArray, fileName: String, mimeType: String, vocab: List<String> = emptyList()): SharedTranscript {
        val safe = fileName.replace(Regex("[\"\r\n]"), "").ifBlank { "audio" }
        val form = Multipart().field("source", "shared").file("file", safe, mimeType.ifBlank { "application/octet-stream" }, audio)
        if (vocab.isNotEmpty()) form.field("vocab", vocab.joinToString("\n"))
        return parseShared(call("POST", "/audio/transcriptions", form.contentType, form.build(), 70_000))
    }

    /**
     * A public link to an audio or video file (Dropbox, Google Drive, a podcast .mp3…): the server lets Mistral
     * download it, so there is no 4 MB limit. YouTube, TikTok and the like come back as "server error 422".
     */
    fun transcribeSharedLink(url: String, vocab: List<String> = emptyList()): SharedTranscript {
        val form = Multipart().field("source", "shared").field("url", url)
        if (vocab.isNotEmpty()) form.field("vocab", vocab.joinToString("\n"))
        // Long recordings take a while: the server may need up to 5 minutes.
        return parseShared(call("POST", "/audio/transcriptions", form.contentType, form.build(), 310_000))
    }

    /** Translates a shared message's text into [language] ("pl", "de", …). */
    fun translateShared(text: String, language: String): String {
        val form = Multipart().field("source", "shared").field("translate", language).field("text", text)
        val body = call("POST", "/audio/transcriptions", form.contentType, form.build(), 70_000)
        return try {
            JSONObject(body).getString("translation").trim()
        } catch (e: org.json.JSONException) {
            throw CloudError(CloudError.Kind.SERVER, "unexpected response")
        }
    }

    fun chat(system: String, user: String): String {
        val payload = JSONObject()
            .put("temperature", 0.1)
            .put("stream", false)
            .put(
                "messages",
                JSONArray()
                    .put(JSONObject().put("role", "system").put("content", system))
                    .put(JSONObject().put("role", "user").put("content", user)),
            )
        val body = payload.toString().toByteArray(Charsets.UTF_8)
        return parseChat(call("POST", "/chat/completions", "application/json; charset=utf-8", body, 15_000))
    }

    /**
     * Dictation in one round trip: the server transcribes and (when [system] is given) rewrites.
     * Returns (raw transcript, rewrite or null), or null when the server has no /dictate yet.
     */
    fun dictate(wav: ByteArray, language: String, system: String?, vocab: List<String> = emptyList(), prefix: String = "", text: String? = null): Pair<String, String?>? {
        // Streaming dictation sends the finished words instead of audio: only the rewrite and the count are left.
        val form = if (text != null) Multipart().field("text", text) else Multipart().file("file", "audio.wav", "audio/wav", wav)
        if (language in Languages.KNOWN) form.field("language", language)
        else if (spoken.isNotEmpty()) form.field("languages", spoken.joinToString(",")).field("hint", hint)
        if (vocab.isNotEmpty()) form.field("vocab", vocab.joinToString("\n"))
        if (prefix.isNotBlank()) form.field("prefix", prefix)
        if (!system.isNullOrBlank()) form.field("system", system)
        val body = try {
            call("POST", "/dictate", form.contentType, form.build(), 40_000)
        } catch (e: CloudError) {
            if (e.kind == CloudError.Kind.SERVER && (e.message?.endsWith("404") == true || e.message?.endsWith("405") == true)) return null
            throw e
        }
        return try {
            val j = JSONObject(body)
            j.optString("text", "").trim() to (if (j.isNull("rewrite")) null else j.optString("rewrite"))
        } catch (e: org.json.JSONException) {
            throw CloudError(CloudError.Kind.SERVER, "unexpected response")
        }
    }

    /** A key for streaming to Mistral while the person speaks, or null when streaming is off or unavailable. */
    fun realtimeTicket(): RealtimeStream.Ticket? = try {
        RealtimeStream.Ticket.parse(call("GET", "/realtime", null, null, 4_000))
    } catch (_: CloudError) { null }

    /** Opens the connection and wakes the server while the person is still speaking. Errors are ignored. */
    fun warm() {
        try {
            val c = URL("$base/dictate").openConnection() as HttpURLConnection
            c.connectTimeout = 5_000; c.readTimeout = 5_000
            // With the sign-in token, the server also checks it now instead of during the dictation.
            if (code.isNotBlank()) c.setRequestProperty("Authorization", "Bearer " + code.trim())
            c.responseCode
            c.disconnect()
        } catch (_: Exception) {}
    }

    private fun call(method: String, path: String, contentType: String?, body: ByteArray?, readTimeoutMs: Int): String {
        if (code.isBlank()) throw CloudError(CloudError.Kind.NO_CODE, "no access code")
        if (!base.startsWith("https://") && !base.startsWith("http://")) {
            throw CloudError(CloudError.Kind.NETWORK, "bad server address")
        }
        val conn = try {
            URL(base + path).openConnection() as HttpURLConnection
        } catch (e: Exception) {
            throw CloudError(CloudError.Kind.NETWORK, "bad server address")
        }
        try {
            conn.requestMethod = method
            conn.connectTimeout = 10_000
            conn.readTimeout = readTimeoutMs
            conn.useCaches = false
            conn.setRequestProperty("Authorization", "Bearer " + code.trim())
            conn.setRequestProperty("Accept", "application/json")
            if (body != null) {
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", contentType)
                conn.setFixedLengthStreamingMode(body.size)
                conn.outputStream.use { it.write(body) }
            }
            val status = conn.responseCode
            val stream = if (status in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
            if (status == 429) shortfall(text)?.let { throw CloudError(CloudError.Kind.LIMIT, "estimate=${it.first} left=${it.second}") }
            if (status == 403) CloudError.blockedUntil(text)?.let { throw CloudError(CloudError.Kind.BLOCKED, it) }
            if (status !in 200..299) throw errorFor(status)
            return text
        } catch (e: CloudError) {
            throw e
        } catch (e: IOException) {
            throw CloudError(CloudError.Kind.NETWORK, e.message ?: "network error")
        } catch (e: org.json.JSONException) {
            throw CloudError(CloudError.Kind.SERVER, "unexpected response")
        } finally {
            conn.disconnect()
        }
    }

    companion object {
        /** Default until 23 Dec 2026. Phones that saved it move to the new one. */
        const val OLD_SERVER = "https://glos-topaz.vercel.app/v1"
        const val DEFAULT_SERVER = "https://glosay.app/v1"

        /** A recording refused before transcribing: (about this many words, words left in the plan). */
        fun shortfall(body: String): Pair<Int, Int>? = try {
            val j = JSONObject(body)
            if (j.has("estimate") && j.has("left")) Pair(j.getInt("estimate"), j.getInt("left")) else null
        } catch (e: org.json.JSONException) { null }

        /** Parses the message of a refused recording ("estimate=1200 left=300"). */
        fun shortfall(e: CloudError): Pair<Int, Int>? =
            Regex("^estimate=(\\d+) left=(\\d+)$").find(e.message.orEmpty())?.let { Pair(it.groupValues[1].toInt(), it.groupValues[2].toInt()) }

        fun errorFor(status: Int): CloudError = when (status) {
            401 -> CloudError(CloudError.Kind.BAD_CODE, "invalid access code")
            413 -> CloudError(CloudError.Kind.TOO_LONG, "recording too long")
            429 -> CloudError(CloudError.Kind.LIMIT, "limit reached")
            else -> CloudError(CloudError.Kind.SERVER, "server error $status")
        }

        fun parseTranscript(body: String): String = try {
            JSONObject(body).optString("text", "").trim()
        } catch (e: org.json.JSONException) {
            throw CloudError(CloudError.Kind.SERVER, "unexpected response")
        }

        fun parseShared(body: String): SharedTranscript = try {
            val j = JSONObject(body)
            SharedTranscript(
                j.getString("text").trim(),
                if (j.isNull("clean")) null else j.optString("clean").trim(),
                if (j.isNull("language")) null else j.optString("language").ifBlank { null },
                j.optBoolean("truncated", false),
            )
        } catch (e: org.json.JSONException) {
            throw CloudError(CloudError.Kind.SERVER, "unexpected response")
        }

        fun parseChat(body: String): String = try {
            JSONObject(body).getJSONArray("choices").getJSONObject(0).getJSONObject("message").optString("content", "")
        } catch (e: org.json.JSONException) {
            throw CloudError(CloudError.Kind.SERVER, "unexpected response")
        }
    }
}

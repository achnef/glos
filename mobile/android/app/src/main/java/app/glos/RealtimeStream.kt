package app.glos

import android.util.Base64
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Streaming dictation: sends the microphone to Mistral's realtime model while the person speaks,
 * so the text is ready when they let go. Glosay Cloud hands out a key that lasts about a minute;
 * the real API key never reaches the phone. Anything unexpected marks the stream as failed and
 * the keyboard uses the normal one-request dictation.
 */
class RealtimeStream(private val ticket: Ticket, private val language: String, private val vocab: List<String>) {
    data class Ticket(val token: String, val url: String, val delayMs: Int) {
        companion object {
            /** Parses GET /v1/realtime. Only Mistral's own address is accepted. */
            fun parse(body: String): Ticket? = try {
                val j = JSONObject(body)
                val token = j.optString("token", "")
                val url = j.optString("url", "")
                if (token.isBlank() || !url.startsWith("wss://api.mistral.ai/")) null
                else Ticket(token, url, j.optInt("delay_ms", 480))
            } catch (_: Exception) { null }
        }
    }

    sealed class Event {
        data class Delta(val text: String) : Event()
        data class Done(val text: String) : Event()
        data class Error(val message: String) : Event()
        object Other : Event()
    }

    companion object {
        private val http: OkHttpClient by lazy { OkHttpClient.Builder().pingInterval(15, TimeUnit.SECONDS).build() }

        fun sessionUpdate(language: String, vocab: List<String>, delayMs: Int): String {
            val session = JSONObject()
                .put("audio_format", JSONObject().put("encoding", "pcm_s16le").put("sample_rate", Wav.RATE))
                .put("target_streaming_delay_ms", delayMs)
            // The person's main (or forced) language as the hint; "auto" without one leaves it open.
            if (language in Languages.KNOWN) session.put("language", language)
            if (vocab.isNotEmpty()) session.put("context_bias", JSONArray(vocab.take(100)))
            return JSONObject().put("type", "session.update").put("session", session).toString()
        }

        /** [pcm] is already 16-bit little-endian. */
        fun appendMessage(pcm: ByteArray, encode: (ByteArray) -> String = { Base64.encodeToString(it, Base64.NO_WRAP) }): String =
            JSONObject().put("type", "input_audio.append").put("audio", encode(pcm)).toString()

        const val END = """{"type":"input_audio.end"}"""

        fun parse(text: String): Event = try {
            val j = JSONObject(text)
            when (j.optString("type")) {
                "transcription.text.delta" -> Event.Delta(j.optString("text", ""))
                "transcription.done" -> Event.Done(j.optString("text", ""))
                "error" -> Event.Error(j.optJSONObject("error")?.optString("message") ?: j.optString("message", "error"))
                else -> Event.Other
            }
        } catch (_: Exception) { Event.Other }
    }

    private val lock = Any()
    private var socket: WebSocket? = null
    private val text = StringBuilder()
    private var finalText: String? = null
    @Volatile var failed = false
        private set
    private val doneLatch = CountDownLatch(1)

    /** Called on a background thread with the text so far, whenever it grows. */
    var onText: ((String) -> Unit)? = null

    fun open() {
        // The short-lived key goes in the subprotocol header, as Mistral asks for apps.
        val req = Request.Builder().url(ticket.url).header("Sec-WebSocket-Protocol", "realtime, ${ticket.token}").build()
        socket = http.newWebSocket(req, object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                when (val e = parse(text)) {
                    is Event.Delta -> {
                        val now = synchronized(lock) { this@RealtimeStream.text.append(e.text); this@RealtimeStream.text.toString() }
                        onText?.invoke(now)
                    }
                    is Event.Done -> {
                        synchronized(lock) { finalText = e.text.ifBlank { this@RealtimeStream.text.toString() } }
                        doneLatch.countDown()
                    }
                    is Event.Error -> fail()
                    Event.Other -> {}
                }
            }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = fail()
            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { if (synchronized(lock) { finalText == null }) fail() }
        })
        socket?.send(sessionUpdate(language, vocab, ticket.delayMs))
    }

    fun append(pcm: ByteArray) {
        if (pcm.isEmpty() || failed) return
        // Large backlogs (audio recorded before the connection opened) go in 0.5 s messages.
        val step = Wav.RATE // 0.5 s of 16-bit audio
        var i = 0
        while (i < pcm.size) {
            val j = minOf(pcm.size, i + step)
            if (socket?.send(appendMessage(pcm.copyOfRange(i, j))) != true) { fail(); return }
            i = j
        }
    }

    /** Ends the audio and waits for the final text. Null if the stream failed or took too long. Call off the main thread. */
    fun end(timeoutMs: Long): String? {
        if (failed) return null
        socket?.send(END)
        doneLatch.await(timeoutMs, TimeUnit.MILLISECONDS)
        val result = synchronized(lock) { finalText }
        cancel()
        return result
    }

    fun cancel() {
        socket?.cancel()
        socket = null
    }

    private fun fail() {
        if (synchronized(lock) { finalText != null }) return
        failed = true
        doneLatch.countDown()
    }
}

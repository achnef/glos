package app.glos

import android.content.Context
import android.content.pm.PackageManager

/** Speech → clean text through Glosay Cloud. Shared by the floating bubble and the keyboard. Call off the main thread. */
object Dictation {
    private val countPool = java.util.concurrent.Executors.newSingleThreadExecutor()

    fun run(
        context: Context, prefs: Prefs, pcm: ByteArray, packageName: String?,
        styleOverride: TextRules.Style? = null, keepHistory: Boolean = true,
        prefix: String = "", durationMs: Long? = null, streamedText: String? = null,
    ): Result<String> = try {
        // Automatic language: a stream that came out in a language the person doesn't speak is dropped, and the
        // recording goes to the server, which checks the language and redoes it.
        val streamed = streamedText?.takeUnless { prefs.speechLanguage.isEmpty() && Languages.isWrongLanguage(it, prefs.spokenLanguages) }
        val data = GlosData(context)
        val token = try { Account(context).bearer() } catch (e: AuthError) {
            throw CloudError(if (e.kind == AuthError.Kind.WRONG_LOGIN) CloudError.Kind.BAD_CODE else CloudError.Kind.NETWORK, e.message ?: "auth")
        }
        val client = CloudClient(prefs.serverUrl, token, prefs.spokenLanguages, prefs.languageHint)
        val style = styleOverride ?: TextRules.styleFor(packageName)
        // Live dictation sends only the tail here; pad very short tails so the speech model accepts them.
        val wav = if (streamed != null) ByteArray(0) else {
            var audio = Wav.trimSilence(pcm)
            if (audio.size < Wav.RATE) audio += ByteArray(Wav.RATE - audio.size)
            Wav.fromPcm16(audio)
        }
        val system = if (prefs.rewrite) TextRules.systemPrompt(style, toneFor(prefs, style), data.words().map { it.word }, prefs.spokenLanguages) else null
        // One round trip when the server supports it; otherwise transcribe, then rewrite.
        // Dictionary words and replacement targets steer the speech model toward the person's names and terms.
        val vocab = vocab(context)
        // Streaming dictation: the words are already known, so only the cleanup is left. Short messages
        // already have punctuation: the safe cleanup here is enough, and the server only counts the words
        // (in the background), so nothing waits for the AI.
        val instant = streamed != null && TextRules.wordCount(streamed) < TextRules.INSTANT_WORDS
        if (instant) countPool.execute { try { client.dictate(ByteArray(0), prefs.speechLanguage, null, text = streamed) } catch (_: Exception) {} }
        val fast = if (instant) null
                   else if (streamed != null) client.dictate(ByteArray(0), prefs.speechLanguage, system, text = streamed)
                   else client.dictate(wav, prefs.speechLanguage, system, vocab, prefix)
        val raw = fast?.first ?: streamed ?: listOf(prefix, client.transcribe(wav, prefs.speechLanguage, vocab)).filter { it.isNotBlank() }.joinToString(" ")
        val snippet = TextRules.matchSnippet(raw, data.snippets().map { it.trigger to it.text })
        val text = snippet ?: run {
            val base = TextRules.basic(raw)
            val rewritten = if (fast != null) {
                fast.second?.let { if (base.isNotEmpty()) TextRules.acceptRewrite(base, it) else base } ?: base
            } else if (!instant && prefs.rewrite && TextRules.wordCount(base) > 2) {
                try {
                    val prompt = TextRules.systemPrompt(style, toneFor(prefs, style), data.words().map { it.word }, prefs.spokenLanguages)
                    TextRules.acceptRewrite(base, client.chat(prompt, base))
                } catch (e: CloudError) {
                    if (e.kind == CloudError.Kind.BAD_CODE || e.kind == CloudError.Kind.BLOCKED) throw e
                    base // the rewrite is a bonus: keep the plain transcript if it fails
                }
            } else base
            TextRules.spokenSymbols(TextRules.applyReplacements(rewritten, data.replacements().map { it.from to it.to }))
        }
        if (keepHistory && text.isNotBlank() && prefs.saveHistory) {
            data.addHistory(HistoryItem(System.currentTimeMillis(), appLabel(context, packageName), text, TextRules.wordCount(text), durationMs ?: Wav.durationMs(pcm.size)))
        }
        prefs.noteDictated(text)
        Result.success(text)
    } catch (e: CloudError) {
        Result.failure(e)
    } catch (e: Exception) {
        Result.failure(CloudError(CloudError.Kind.SERVER, e.message ?: "error"))
    }

    /** Live dictation: transcribes one finished piece (no rewrite). Returns null on failure. Call off the main thread. */
    fun transcribePiece(context: Context, prefs: Prefs, pcm: ByteArray): String? = try {
        val data = GlosData(context)
        val client = CloudClient(prefs.serverUrl, Account(context).bearer(), prefs.spokenLanguages, prefs.languageHint)
        val vocab = vocab(context)
        val wav = Wav.fromPcm16(Wav.trimSilence(pcm))
        client.dictate(wav, prefs.speechLanguage, null, vocab)?.first ?: client.transcribe(wav, prefs.speechLanguage, vocab)
    } catch (_: Exception) { null }

    /** Called when recording starts: refreshes the sign-in and warms the connection. Call off the main thread. */
    /** Dictionary words and replacement targets, which steer the speech model toward the person's names and terms. */
    fun vocab(context: Context): List<String> {
        if (!Prefs(context).speechHints) return emptyList()
        val data = GlosData(context)
        return (data.words().map { it.word } + data.replacements().map { it.to })
            .map { it.trim() }.mapNotNull { hint(it) }.filter { it.isNotEmpty() && it.length <= 80 }.distinctBy { it.lowercase() }.take(100)
    }

    /**
     * A speech hint with digits or symbols ("Achref05") makes the speech model write it whenever it hears
     * something close ("Achref"), so such entries are hinted by their leading letters, or not at all.
     * Same rule as hintWords in cloud/lib/dictionary-guard.ts and Personal.hint on iPhone.
     */
    fun hint(word: String): String? {
        if (word.all { it.isLetter() || it.isWhitespace() || it in "'’.-" }) return word
        val stem = word.takeWhile { it.isLetter() }
        return if (stem.length >= 2) stem else null
    }

    /**
     * A streaming key from Glosay Cloud, or null when streaming is off or unavailable. Call off the main thread.
     * The key works for several dictations until it expires; [fresh] asks for a new one after a failed connection.
     */
    fun realtimeTicket(context: Context, prefs: Prefs, fresh: Boolean = false): RealtimeStream.Ticket? {
        val token = try { Account(context).bearer() } catch (_: Exception) { return null }
        val key = prefs.serverUrl + "|" + token
        if (!fresh) RealtimeStream.TicketCache.get(key)?.let { return it }
        return CloudClient(prefs.serverUrl, token).realtimeTicket().also { RealtimeStream.TicketCache.set(key, it) }
    }

    fun warm(context: Context, prefs: Prefs) {
        val token = try { Account(context).bearer() } catch (_: Exception) { return }
        CloudClient(prefs.serverUrl, token).warm()
        // Also the streaming key, so live words start without waiting for it.
        realtimeTicket(context, prefs)
    }

    fun toneFor(prefs: Prefs, style: TextRules.Style): TextRules.Tone? {
        val key = when (style) {
            TextRules.Style.CHAT -> "chat"
            TextRules.Style.EMAIL -> "email"
            TextRules.Style.DEFAULT -> "other"
            else -> return null // notes and AI prompts keep their own rules
        }
        return when (prefs.tone(key)) {
            "formal" -> TextRules.Tone.FORMAL
            "very_casual" -> TextRules.Tone.VERY_CASUAL
            else -> TextRules.Tone.CASUAL
        }
    }

    private fun appLabel(context: Context, pkg: String?): String {
        if (pkg.isNullOrBlank()) return ""
        return try {
            val pm = context.packageManager
            pm.getApplicationLabel(pm.getApplicationInfo(pkg, PackageManager.GET_META_DATA)).toString()
        } catch (_: Exception) { "" }
    }
}

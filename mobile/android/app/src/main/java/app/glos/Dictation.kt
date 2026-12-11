package app.glos

import android.content.Context
import android.content.pm.PackageManager

/** Speech → clean text through Głos Cloud. Shared by the floating bubble and the keyboard. Call off the main thread. */
object Dictation {
    fun run(context: Context, prefs: Prefs, pcm: ByteArray, packageName: String?): Result<String> = try {
        val data = GlosData(context)
        val token = try { Account(context).bearer() } catch (e: AuthError) {
            throw CloudError(if (e.kind == AuthError.Kind.WRONG_LOGIN) CloudError.Kind.BAD_CODE else CloudError.Kind.NETWORK, e.message ?: "auth")
        }
        val client = CloudClient(prefs.serverUrl, token)
        val raw = client.transcribe(Wav.fromPcm16(pcm), prefs.language)
        val snippet = TextRules.matchSnippet(raw, data.snippets().map { it.trigger to it.text })
        val text = snippet ?: run {
            val base = TextRules.basic(raw)
            val style = TextRules.styleFor(packageName)
            val rewritten = if (prefs.rewrite && base.isNotEmpty()) {
                try {
                    val prompt = TextRules.systemPrompt(style, toneFor(prefs, style), data.words().map { it.word })
                    TextRules.acceptRewrite(base, client.chat(prompt, base))
                } catch (e: CloudError) {
                    if (e.kind == CloudError.Kind.BAD_CODE) throw e
                    base // the rewrite is a bonus: keep the plain transcript if it fails
                }
            } else base
            TextRules.applyReplacements(rewritten, data.replacements().map { it.from to it.to })
        }
        if (text.isNotBlank() && prefs.saveHistory) {
            data.addHistory(HistoryItem(System.currentTimeMillis(), appLabel(context, packageName), text, TextRules.wordCount(text), Wav.durationMs(pcm.size)))
        }
        Result.success(text)
    } catch (e: CloudError) {
        Result.failure(e)
    } catch (e: Exception) {
        Result.failure(CloudError(CloudError.Kind.SERVER, e.message ?: "error"))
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

package app.glos

/** Speech → clean text through Głos Cloud. Shared by the floating bubble and the keyboard. Call off the main thread. */
object Dictation {
    fun run(prefs: Prefs, pcm: ByteArray, packageName: String?): Result<String> = try {
        val client = CloudClient(prefs.serverUrl, prefs.accessCode)
        val base = TextRules.basic(client.transcribe(Wav.fromPcm16(pcm), prefs.language))
        val text = if (prefs.rewrite && base.isNotEmpty()) {
            try {
                TextRules.acceptRewrite(base, client.chat(TextRules.systemPrompt(TextRules.styleFor(packageName)), base))
            } catch (e: CloudError) {
                if (e.kind == CloudError.Kind.BAD_CODE) throw e
                base // the rewrite is a bonus: keep the plain transcript if it fails
            }
        } else base
        Result.success(text)
    } catch (e: CloudError) {
        Result.failure(e)
    } catch (e: Exception) {
        Result.failure(CloudError(CloudError.Kind.SERVER, e.message ?: "error"))
    }
}

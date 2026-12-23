package app.glos

import android.content.Context

/** The keyboard's few settings, stored privately on the phone (backups are off). */
class Prefs(context: Context) {
    private val p = context.applicationContext.getSharedPreferences("glos", Context.MODE_PRIVATE)

    var serverUrl: String
        get() = p.getString("server", null)?.takeIf { it.isNotBlank() && it != CloudClient.OLD_SERVER } ?: CloudClient.DEFAULT_SERVER
        set(v) = p.edit().putString("server", v.trim()).apply()

    var accessCode: String
        get() = p.getString("code", "") ?: ""
        set(v) = p.edit().putString("code", v.trim()).apply()

    /** "auto" (recommended: learns the main language) or one language code to force it. */
    var language: String
        get() = p.getString("lang", "auto") ?: "auto"
        set(v) = p.edit().putString("lang", v).apply()

    /** The languages the person speaks, in order of preference. */
    var spokenLanguages: List<String>
        get() = (p.getString("spoken_langs", null) ?: "pl,en").split(",").filter { it in Languages.KNOWN }.ifEmpty { listOf("pl") }
        set(v) = p.edit().putString("spoken_langs", v.joinToString(",")).apply()

    /** Languages of the last dictations, so "auto" learns the main one. */
    var recentLanguages: List<String>
        get() = (p.getString("recent_langs", "") ?: "").split(",").filter { it.isNotEmpty() }
        set(v) = p.edit().putString("recent_langs", v.joinToString(",")).apply()

    /** What the speech model is told: a forced language, or in "auto" the person's main language. */
    /** What the speech model is told: a forced language, or "" to let it detect (auto with several languages). */
    val speechLanguage: String get() = Languages.forModel(language, spokenLanguages)

    /** The person's main language (learned in "auto"), for the server's retry when automatic detection guesses wrong. */
    val languageHint: String get() = Languages.hint(language, spokenLanguages, recentLanguages)

    /** Call with every finished dictation so "auto" keeps learning. */
    fun noteDictated(text: String) {
        if (language != "auto") return
        recentLanguages = Languages.record(Languages.detect(text, spokenLanguages), recentLanguages)
    }

    /** Rewrite with AI in the style of the current app (on by default). */
    var rewrite: Boolean
        get() = p.getBoolean("rewrite", true)
        set(v) = p.edit().putBoolean("rewrite", v).apply()

    var askedMic: Boolean
        get() = p.getBoolean("asked_mic", false)
        set(v) = p.edit().putBoolean("asked_mic", v).apply()

    /** Bubble position chosen by dragging: which screen edge, and height above the keyboard. */
    var bubbleLeft: Boolean
        get() = p.getBoolean("bubble_left", false)
        set(v) = p.edit().putBoolean("bubble_left", v).apply()

    var bubbleLift: Int
        get() = p.getInt("bubble_lift", 0)
        set(v) = p.edit().putInt("bubble_lift", v).apply()

    /** Tone per app type: "formal", "casual" or "very_casual". */
    fun tone(category: String): String = p.getString("tone_$category", when (category) { "email" -> "formal"; "chat" -> "casual"; else -> "casual" })!!
    fun setTone(category: String, v: String) = p.edit().putString("tone_$category", v).apply()

    /** Bubble size in dp: 40, 48 or 56. */
    var bubbleSize: Int
        get() = p.getInt("bubble_size", 48).coerceIn(40, 56)
        set(v) = p.edit().putInt("bubble_size", v).apply()

    var haptics: Boolean
        get() = p.getBoolean("haptics", true)
        set(v) = p.edit().putBoolean("haptics", v).apply()

    var bubbleEnabled: Boolean
        get() = p.getBoolean("bubble_on", true)
        set(v) = p.edit().putBoolean("bubble_on", v).apply()

    /** Send the dictionary to speech recognition as hints (experimental outside English; switch off to compare). */
    var speechHints: Boolean
        get() = p.getBoolean("speech_hints", true)
        set(v) = p.edit().putBoolean("speech_hints", v).apply()

    var saveHistory: Boolean
        get() = p.getBoolean("save_history", true)
        set(v) = p.edit().putBoolean("save_history", v).apply()

    var wordsTotal: Long
        get() = p.getLong("words", 0L)
        set(v) = p.edit().putLong("words", v).apply()
}

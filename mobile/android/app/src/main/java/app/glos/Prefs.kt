package app.glos

import android.content.Context

/** The keyboard's few settings, stored privately on the phone (backups are off). */
class Prefs(context: Context) {
    private val p = context.applicationContext.getSharedPreferences("glos", Context.MODE_PRIVATE)

    var serverUrl: String
        get() = p.getString("server", null)?.takeIf { it.isNotBlank() } ?: CloudClient.DEFAULT_SERVER
        set(v) = p.edit().putString("server", v.trim()).apply()

    var accessCode: String
        get() = p.getString("code", "") ?: ""
        set(v) = p.edit().putString("code", v.trim()).apply()

    /** "auto", "pl" or "en". */
    var language: String
        get() = p.getString("lang", "auto") ?: "auto"
        set(v) = p.edit().putString("lang", v).apply()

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

    var wordsTotal: Long
        get() = p.getLong("words", 0L)
        set(v) = p.edit().putLong("words", v).apply()
}

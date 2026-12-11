package app.glos

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Calendar

data class HistoryItem(val ts: Long, val app: String, val text: String, val words: Int, val durationMs: Long)
data class DictWord(val word: String)
data class Replacement(val from: String, val to: String)
data class Snippet(val trigger: String, val text: String)

/** Stats shown on the home screen, computed from local history. Pure, so it is unit-tested. */
data class Stats(val weekWords: Int, val savedMinutes: Int, val wpm: Int, val streak: Int, val days: IntArray, val totalWords: Int)

object StatsCalc {
    private const val TYPING_WPM = 40.0

    fun dayStart(ts: Long): Long = Calendar.getInstance().apply {
        timeInMillis = ts; set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    fun compute(items: List<HistoryItem>, now: Long = System.currentTimeMillis()): Stats {
        val today = dayStart(now)
        val day = 24 * 3600 * 1000L
        val days = IntArray(7) // index 6 = today
        var weekWords = 0
        var savedMs = 0.0
        var words = 0
        var ms = 0L
        val activeDays = HashSet<Long>()
        for (h in items) {
            val d = dayStart(h.ts)
            activeDays.add(d)
            val ago = ((today - d) / day).toInt()
            if (ago in 0..6) { days[6 - ago] += h.words; weekWords += h.words }
            savedMs += maxOf(0.0, h.words / TYPING_WPM * 60_000 - h.durationMs)
            words += h.words
            ms += h.durationMs
        }
        var streak = 0
        var cursor = if (activeDays.contains(today)) today else today - day
        while (activeDays.contains(cursor)) { streak++; cursor -= day }
        val wpm = if (ms > 0) (words / (ms / 60_000.0)).toInt() else 0
        return Stats(weekWords, (savedMs / 60_000).toInt(), wpm, streak, days, words)
    }
}

/** Everything the app keeps on the phone: history, dictionary, replacements, snippets and styles. Nothing leaves the device. */
class GlosData(context: Context) {
    private val dir = context.applicationContext.filesDir
    private val lock = Any()

    private fun read(name: String): JSONArray = synchronized(lock) {
        val f = File(dir, name)
        if (!f.exists()) JSONArray() else try { JSONArray(f.readText()) } catch (_: Exception) { JSONArray() }
    }

    private fun write(name: String, a: JSONArray) = synchronized(lock) {
        val tmp = File(dir, "$name.tmp")
        tmp.writeText(a.toString())
        tmp.renameTo(File(dir, name))
    }

    // ---- history ----
    fun history(): List<HistoryItem> {
        val a = read("history.json")
        return (0 until a.length()).map { a.getJSONObject(it) }.map {
            HistoryItem(it.optLong("ts"), it.optString("app"), it.optString("text"), it.optInt("words"), it.optLong("ms"))
        }.sortedByDescending { it.ts }
    }

    fun addHistory(item: HistoryItem) {
        val list = history().toMutableList()
        list.add(0, item)
        val a = JSONArray()
        list.take(1000).forEach {
            a.put(JSONObject().put("ts", it.ts).put("app", it.app).put("text", it.text).put("words", it.words).put("ms", it.durationMs))
        }
        write("history.json", a)
    }

    fun deleteHistory(ts: Long) {
        val a = JSONArray()
        history().filter { it.ts != ts }.forEach {
            a.put(JSONObject().put("ts", it.ts).put("app", it.app).put("text", it.text).put("words", it.words).put("ms", it.durationMs))
        }
        write("history.json", a)
    }

    fun clearHistory() = write("history.json", JSONArray())

    // ---- dictionary, replacements, snippets ----
    fun words(): List<DictWord> = read("words.json").let { a -> (0 until a.length()).map { DictWord(a.getString(it)) } }
    fun setWords(list: List<DictWord>) = write("words.json", JSONArray().apply { list.forEach { put(it.word) } })

    fun replacements(): List<Replacement> = read("replacements.json").let { a ->
        (0 until a.length()).map { a.getJSONObject(it) }.map { Replacement(it.optString("from"), it.optString("to")) }
    }
    fun setReplacements(list: List<Replacement>) =
        write("replacements.json", JSONArray().apply { list.forEach { put(JSONObject().put("from", it.from).put("to", it.to)) } })

    fun snippets(): List<Snippet> = read("snippets.json").let { a ->
        (0 until a.length()).map { a.getJSONObject(it) }.map { Snippet(it.optString("trigger"), it.optString("text")) }
    }
    fun setSnippets(list: List<Snippet>) =
        write("snippets.json", JSONArray().apply { list.forEach { put(JSONObject().put("trigger", it.trigger).put("text", it.text)) } })
}

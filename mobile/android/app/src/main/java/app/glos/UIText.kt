package app.glos

import android.content.Context

/**
 * The app's text in the UI language. Polish and English are written in the code (`t("…", "…")`);
 * the other languages come from res/raw/ui_text.tsv (generated from i18n/strings.json by
 * scripts/i18n.mjs), looked up by the English text. Text with parts filled in at runtime
 * ("3 of 5 words") is matched against entries with {0}, {1}… in them. Same as GlosCore/UIText.swift.
 */
object UIText {
    /** Every language the app's text comes in. */
    val LANGUAGES = setOf("pl", "en", "uk", "cs", "sk", "de", "es", "fr", "it", "pt", "nl")

    private class Template(val regex: Regex, val order: List<Int>, val row: List<String>)
    private class Table(val columns: Map<String, Int>, val exact: Map<String, List<String>>, val templates: List<Template>)

    @Volatile private var table: Table? = null
    private val placeholder = Regex("""\{(\d)\}""")

    /** The app's text language: the phone's language when Glosay has it, otherwise English. */
    fun language(context: Context): String {
        val code = context.resources.configuration.locales[0].language.lowercase()
        return if (code in LANGUAGES) code else "en"
    }

    /** Polish, English or a translation of the English, by the phone's language. */
    fun pick(context: Context, pl: String, en: String): String = when (val lang = language(context)) {
        "pl" -> pl
        "en" -> en
        else -> translate(context, en, lang)
    }

    fun translate(context: Context, en: String, lang: String): String {
        val t = table ?: load(context).also { table = it }
        return lookup(t, en, lang)
    }

    /** For tests: the same lookup on a table given as TSV text. */
    internal fun translate(tsv: String, en: String, lang: String): String = lookup(parse(tsv), en, lang)

    private fun lookup(t: Table, en: String, lang: String): String {
        val col = t.columns[lang] ?: return en
        t.exact[en]?.let { row -> return row.getOrElse(col) { en } }
        for (tpl in t.templates) {
            val m = tpl.regex.matchEntire(en) ?: continue
            var out = tpl.row.getOrNull(col) ?: continue
            tpl.order.forEachIndexed { i, n -> out = out.replace("{$n}", m.groupValues[i + 1]) }
            return out
        }
        return en
    }

    private fun load(context: Context): Table =
        context.resources.openRawResource(R.raw.ui_text).bufferedReader(Charsets.UTF_8).use { parse(it.readText()) }

    private fun unescape(s: String): String {
        if ('\\' !in s) return s
        val out = StringBuilder(s.length)
        var i = 0
        while (i < s.length) {
            val c = s[i]
            if (c == '\\' && i + 1 < s.length) {
                out.append(when (val n = s[i + 1]) { 'n' -> '\n'; 't' -> '\t'; else -> n }); i += 2
            } else { out.append(c); i++ }
        }
        return out.toString()
    }

    private fun parse(tsv: String): Table {
        val lines = tsv.split('\n').filter { it.isNotEmpty() }
        if (lines.isEmpty()) return Table(emptyMap(), emptyMap(), emptyList())
        val columns = lines[0].split('\t').drop(1).withIndex().associate { (i, c) -> c to i }
        val exact = HashMap<String, List<String>>()
        val templates = ArrayList<Template>()
        for (line in lines.drop(1)) {
            val cells = line.split('\t').map { unescape(it) }
            if (cells.size < 2) continue
            val en = cells[0]
            val row = cells.drop(1)
            exact[en] = row
            val marks = placeholder.findAll(en).toList()
            if (marks.isEmpty()) continue
            val pattern = StringBuilder()
            var last = 0
            for (m in marks) {
                pattern.append(Regex.escape(en.substring(last, m.range.first))).append("(.*?)")
                last = m.range.last + 1
            }
            pattern.append(Regex.escape(en.substring(last)))
            templates += Template(Regex(pattern.toString(), RegexOption.DOT_MATCHES_ALL), marks.map { it.groupValues[1].toInt() }, row)
        }
        return Table(columns, exact, templates)
    }
}

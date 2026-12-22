package app.glos

import android.content.Context
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import androidx.compose.ui.graphics.toArgb
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * A full keyboard drawn in one view: letters, numbers and symbols, Polish letters on long-press,
 * shift and caps lock, sliding the space bar to move the cursor. No dead gaps between keys.
 */
class KeysView(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    enum class Mode { LETTERS, NUMBERS, SYMBOLS }
    enum class Shift { OFF, ON, LOCKED }

    sealed class Kind {
        data class Ch(val s: String) : Kind()
        object ShiftKey : Kind()
        object Delete : Kind()
        data class ModeKey(val to: Mode) : Kind()
        object Space : Kind()
        object Ret : Kind()
        object Globe : Kind()
    }

    class Key(val kind: Kind, val width: Float) { val rect = RectF() }

    interface Listener {
        fun onKeyText(s: String)
        fun onKeyDelete()
        fun onKeySpace()
        fun onKeyReturn()
        fun onKeyShift()
        fun onKeyCursor(offset: Int)
        fun onKeyGlobe()
        fun onKeyGlobeLong()
        fun onKeyFeedback(v: View)
    }

    var listener: Listener? = null
    var mode = Mode.LETTERS
        set(v) { if (field != v) { field = v; rebuild() } }
    var shift = Shift.ON
        set(v) { if (field != v) { field = v; invalidate() } }
    var showGlobe = true
        set(v) { if (field != v) { field = v; rebuild() } }
    var returnLabel: String? = null
        set(v) { field = v; invalidate() }
    var returnProminent = false
        set(v) { field = v; invalidate() }

    private val dp = resources.displayMetrics.density
    private val sidePad = 3 * dp
    private val gap = 6 * dp
    private val rowGap = 10 * dp
    private val topPad = 6 * dp
    private val radius = 6 * dp

    private var rows: List<List<Key>> = emptyList()
    private val main = Handler(Looper.getMainLooper())

    private val keyPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private val iconDelete = context.getDrawable(R.drawable.ic_backspace)?.mutate()
    private val iconEnter = context.getDrawable(R.drawable.ic_enter)?.mutate()
    private val iconGlobe = context.getDrawable(R.drawable.ic_globe)?.mutate()

    // touch state
    private var activePointer = -1
    private var active: Key? = null
    private var alts: List<String> = emptyList()
    private var altIndex = 0
    private var altRect = RectF()
    private var spaceStartX = 0f
    private var cursorSteps = 0
    private var cursorMode = false
    private var repeatDelay = 450L

    private val longPress = Runnable { showAlternates() }
    private val repeat = object : Runnable {
        override fun run() {
            listener?.onKeyDelete()
            repeatDelay = max(50L, (repeatDelay * 0.75).toLong())
            main.postDelayed(this, repeatDelay)
        }
    }

    init {
        rebuild()
    }

    private val dark: Boolean
        get() = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    // ---------------------------------------------------------------- layout

    private fun layoutRows(): List<List<Key>> {
        fun ch(s: String, w: Float = 1f) = Key(Kind.Ch(s), w)
        val bottom = mutableListOf(Key(Kind.ModeKey(if (mode == Mode.LETTERS) Mode.NUMBERS else Mode.LETTERS), 1.3f))
        if (showGlobe) bottom.add(Key(Kind.Globe, 1.1f))
        bottom.add(Key(Kind.Ch(","), 1f))
        bottom.add(Key(Kind.Space, 0f))
        bottom.add(Key(Kind.Ch("."), 1f))
        bottom.add(Key(Kind.Ret, 1.7f))
        return when (mode) {
            Mode.LETTERS -> listOf(
                "qwertyuiop".map { ch(it.toString()) },
                "asdfghjkl".map { ch(it.toString()) },
                listOf(Key(Kind.ShiftKey, 1.4f)) + "zxcvbnm".map { ch(it.toString()) } + listOf(Key(Kind.Delete, 1.4f)),
                bottom,
            )
            Mode.NUMBERS -> listOf(
                "1234567890".map { ch(it.toString()) },
                listOf("@", "#", "zł", "_", "&", "-", "+", "(", ")", "/").map { ch(it) },
                listOf(Key(Kind.ModeKey(Mode.SYMBOLS), 1.4f)) + listOf("*", "\"", "'", ":", ";", "!", "?").map { ch(it) } + listOf(Key(Kind.Delete, 1.4f)),
                bottom,
            )
            Mode.SYMBOLS -> listOf(
                listOf("~", "`", "|", "•", "√", "π", "÷", "×", "¶", "∆").map { ch(it) },
                listOf("€", "$", "£", "¥", "^", "°", "=", "{", "}", "\\").map { ch(it) },
                listOf(Key(Kind.ModeKey(Mode.NUMBERS), 1.4f)) + listOf("%", "©", "®", "™", "[", "]", "<", ">").map { ch(it, 0.9f) } + listOf(Key(Kind.Delete, 1.4f)),
                bottom,
            )
        }
    }

    private fun rebuild() {
        cancel()
        rows = layoutRows()
        requestLayout()
        positionKeys()
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = (4 * 46 * dp + 3 * rowGap + topPad + 6 * dp).toInt()
        setMeasuredDimension(w, h)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        positionKeys()
    }

    private fun positionKeys() {
        if (width == 0 || rows.isEmpty()) return
        val w = width - sidePad * 2
        val unit = (w - gap * 9) / 10
        val keyH = (height - topPad - rowGap * (rows.size - 1) - 6 * dp) / rows.size
        rows.forEachIndexed { r, row ->
            val y = topPad + r * (keyH + rowGap)
            val fixed = row.sumOf { (if (it.width > 0) it.width * unit else 0f).toDouble() }.toFloat() + gap * (row.size - 1)
            val flexCount = row.count { it.width == 0f }
            val flexW = if (flexCount > 0) max(unit, (w - fixed) / flexCount) else 0f
            val widths = row.map { if (it.width > 0) it.width * unit else flexW }
            val edges = flexCount == 0 && row.size > 2 && row.first().kind !is Kind.Ch && row.last().kind !is Kind.Ch
            if (edges) {
                // Shift and delete hug the edges; the letters stay centred.
                val mid = widths.subList(1, widths.size - 1)
                val midTotal = mid.sum() + gap * (mid.size - 1)
                row.first().rect.set(sidePad, y, sidePad + widths.first(), y + keyH)
                var x = sidePad + (w - midTotal) / 2
                for (i in 1 until row.size - 1) { row[i].rect.set(x, y, x + widths[i], y + keyH); x += widths[i] + gap }
                row.last().rect.set(sidePad + w - widths.last(), y, sidePad + w, y + keyH)
            } else {
                val total = widths.sum() + gap * (row.size - 1)
                var x = sidePad + max(0f, (w - total) / 2)
                row.forEachIndexed { i, k -> k.rect.set(x, y, x + widths[i], y + keyH); x += widths[i] + gap }
            }
        }
    }

    // ---------------------------------------------------------------- drawing

    /** Key, special key, ink and shadow colours, from the Glosay design tokens. */
    private fun colors(): IntArray = intArrayOf(
        Tokens.Keyboard.key.pick(dark).toArgb(), Tokens.Keyboard.keyAlt.pick(dark).toArgb(), Tokens.Keyboard.keyInk.pick(dark).toArgb(),
        if (dark) Color.argb(140, 0, 0, 0) else Color.argb(70, 0, 0, 0),
    )

    private fun isSpecial(k: Key) = k.kind !is Kind.Ch && k.kind != Kind.Space

    private fun label(k: Key): String? = when (val kind = k.kind) {
        is Kind.Ch -> display(kind.s)
        is Kind.ShiftKey -> if (shift == Shift.LOCKED) "⇪" else "⇧"
        is Kind.ModeKey -> when (kind.to) { Mode.LETTERS -> "ABC"; Mode.NUMBERS -> if (mode == Mode.SYMBOLS) "?123" else "?123"; Mode.SYMBOLS -> "=\\<" }
        is Kind.Space -> if (cursorMode && active === k) "" else context.getString(R.string.kb_space_label)
        is Kind.Ret -> returnLabel
        else -> null
    }

    private fun display(s: String) = if (mode == Mode.LETTERS && shift != Shift.OFF) s.uppercase() else s

    override fun onDraw(canvas: Canvas) {
        val (normal, alt, ink, shadow) = colors().let { listOf(it[0], it[1], it[2], it[3]) }
        val blue = Tokens.Keyboard.action.pick(dark).toArgb()
        shadowPaint.color = shadow
        for (row in rows) for (k in row) {
            val pressed = active === k
            val prominent = k.kind == Kind.Ret && returnProminent
            val shiftOn = k.kind == Kind.ShiftKey && shift != Shift.OFF
            val base = when {
                prominent -> blue
                shiftOn -> normal
                isSpecial(k) -> alt
                else -> normal
            }
            keyPaint.color = if (pressed) (if (base == normal) alt else normal) else base
            canvas.drawRoundRect(k.rect.left, k.rect.top + dp, k.rect.right, k.rect.bottom + dp, radius, radius, shadowPaint)
            canvas.drawRoundRect(k.rect, radius, radius, keyPaint)
            // White on cobalt in light mode, ink on light cobalt in dark mode (contrast, design/tokens.json).
            val fg = if (prominent) Tokens.Keyboard.onAction.pick(dark).toArgb() else ink
            val icon = when (k.kind) {
                Kind.Delete -> iconDelete
                Kind.Globe -> iconGlobe
                Kind.Ret -> if (returnLabel == null) iconEnter else null
                else -> null
            }
            if (icon != null) {
                val s = (22 * dp).toInt()
                val cx = k.rect.centerX().toInt(); val cy = k.rect.centerY().toInt()
                icon.setBounds(cx - s / 2, cy - s / 2, cx + s / 2, cy + s / 2)
                icon.colorFilter = PorterDuffColorFilter(fg, PorterDuff.Mode.SRC_IN)
                icon.draw(canvas)
                continue
            }
            val text = label(k) ?: continue
            textPaint.color = if (k.kind == Kind.Space) Color.argb(150, Color.red(ink), Color.green(ink), Color.blue(ink)) else fg
            val single = k.kind is Kind.Ch && text.length == 1
            textPaint.textSize = (if (single) 23 else if (k.kind == Kind.ShiftKey) 22 else 15) * dp
            textPaint.typeface = if (single) Typeface.DEFAULT else Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            val y = k.rect.centerY() - (textPaint.descent() + textPaint.ascent()) / 2
            canvas.drawText(text, k.rect.centerX(), y, textPaint)
        }
        drawPopup(canvas, normal, ink, blue, shadow)
    }

    private fun drawPopup(canvas: Canvas, bg: Int, ink: Int, blue: Int, shadow: Int) {
        val k = active ?: return
        val kind = k.kind as? Kind.Ch ?: return
        if (alts.isNotEmpty()) {
            shadowPaint.color = shadow
            canvas.drawRoundRect(altRect.left, altRect.top + 2 * dp, altRect.right, altRect.bottom + 2 * dp, 10 * dp, 10 * dp, shadowPaint)
            keyPaint.color = bg
            canvas.drawRoundRect(altRect, 10 * dp, 10 * dp, keyPaint)
            val cellW = (altRect.width() - 8 * dp) / alts.size
            alts.forEachIndexed { i, s ->
                val cell = RectF(altRect.left + 4 * dp + i * cellW, altRect.top + 4 * dp, altRect.left + 4 * dp + (i + 1) * cellW, altRect.bottom - 4 * dp)
                if (i == altIndex) { keyPaint.color = blue; canvas.drawRoundRect(cell, radius, radius, keyPaint) }
                textPaint.color = if (i == altIndex) Color.WHITE else ink
                textPaint.textSize = (if (s.length > 1) 18 else 24) * dp
                textPaint.typeface = Typeface.DEFAULT
                canvas.drawText(s, cell.centerX(), cell.centerY() - (textPaint.descent() + textPaint.ascent()) / 2, textPaint)
            }
            return
        }
        // Enlarged letter above the pressed key.
        val r = RectF(k.rect.left - 6 * dp, k.rect.top - k.rect.height() - 10 * dp, k.rect.right + 6 * dp, k.rect.top - 4 * dp)
        shadowPaint.color = shadow
        canvas.drawRoundRect(r.left, r.top + 2 * dp, r.right, r.bottom + 2 * dp, 8 * dp, 8 * dp, shadowPaint)
        keyPaint.color = bg
        canvas.drawRoundRect(r, 8 * dp, 8 * dp, keyPaint)
        textPaint.color = ink
        textPaint.textSize = 30 * dp
        textPaint.typeface = Typeface.DEFAULT
        canvas.drawText(display(kind.s), r.centerX(), r.centerY() - (textPaint.descent() + textPaint.ascent()) / 2, textPaint)
    }

    // ---------------------------------------------------------------- touch

    private fun keyAt(x: Float, y: Float): Key? {
        var best: Key? = null
        var bestD = Float.MAX_VALUE
        for (row in rows) for (k in row) {
            val l = k.rect.left - gap / 2; val r = k.rect.right + gap / 2
            val t = k.rect.top - rowGap / 2; val b = k.rect.bottom + rowGap / 2
            if (x in l..r && y in t..b) return k
            val dx = max(max(l - x, 0f), x - r); val dy = max(max(t - y, 0f), y - b)
            val d = dx * dx + dy * dy
            if (d < bestD) { bestD = d; best = k }
        }
        return if (bestD < 900 * dp * dp) best else null
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                // A second finger lands: finish the first key now (fast typing rolls over).
                if (active != null) commit()
                val i = e.actionIndex
                val k = keyAt(e.getX(i), e.getY(i)) ?: return true
                activePointer = e.getPointerId(i)
                begin(k, e.getX(i))
            }
            MotionEvent.ACTION_MOVE -> {
                val i = e.findPointerIndex(activePointer)
                if (i < 0) return true
                move(e.getX(i), e.getY(i))
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> {
                if (e.getPointerId(e.actionIndex) == activePointer) commit()
                if (e.actionMasked == MotionEvent.ACTION_UP) performClick()
            }
            MotionEvent.ACTION_CANCEL -> cancel()
        }
        return true
    }

    override fun performClick(): Boolean = super.performClick()

    private fun begin(k: Key, x: Float) {
        active = k
        alts = emptyList()
        listener?.onKeyFeedback(this)
        when (val kind = k.kind) {
            is Kind.Ch -> if (ALTERNATES.containsKey(kind.s.lowercase())) main.postDelayed(longPress, 380)
            Kind.Delete -> {
                listener?.onKeyDelete()
                repeatDelay = 450L
                main.postDelayed(repeat, repeatDelay)
            }
            Kind.ShiftKey -> listener?.onKeyShift()
            Kind.Space -> { spaceStartX = x; cursorSteps = 0; cursorMode = false }
            Kind.Globe -> main.postDelayed(globeLong, 500)
            else -> {}
        }
        invalidate()
    }

    private val globeLong = Runnable {
        if (active?.kind == Kind.Globe) { listener?.onKeyGlobeLong(); active = null; invalidate() }
    }

    private fun move(x: Float, y: Float) {
        val k = active ?: return
        if (alts.isNotEmpty()) {
            val cellW = (altRect.width() - 8 * dp) / alts.size
            altIndex = min(alts.size - 1, max(0, ((x - altRect.left - 4 * dp) / cellW).toInt()))
            invalidate()
            return
        }
        when (k.kind) {
            Kind.Space -> {
                val dx = x - spaceStartX
                if (!cursorMode && abs(dx) > 14 * dp) { cursorMode = true; invalidate() }
                if (cursorMode) {
                    val steps = (dx / (9 * dp)).toInt()
                    if (steps != cursorSteps) { listener?.onKeyCursor(steps - cursorSteps); cursorSteps = steps }
                }
            }
            is Kind.Ch -> {
                // Slide to a neighbouring key, like other keyboards.
                val n = keyAt(x, y)
                if (n != null && n !== k && n.kind is Kind.Ch) {
                    main.removeCallbacks(longPress)
                    active = n
                    if (ALTERNATES.containsKey((n.kind as Kind.Ch).s.lowercase())) main.postDelayed(longPress, 380)
                    invalidate()
                }
            }
            else -> {}
        }
    }

    private fun showAlternates() {
        val k = active ?: return
        val s = (k.kind as? Kind.Ch)?.s ?: return
        val list = ALTERNATES[s.lowercase()] ?: return
        val shown = listOf(display(s)) + if (mode == Mode.LETTERS && shift != Shift.OFF) list.map { it.uppercase() } else list
        val cellW = max(36 * dp, k.rect.width() + 4 * dp)
        val w = cellW * shown.size + 8 * dp
        var left = k.rect.centerX() - cellW / 2 - 4 * dp
        left = min(max(2 * dp, left), width - w - 2 * dp)
        altRect = RectF(left, k.rect.top - k.rect.height() - 12 * dp, left + w, k.rect.top - 4 * dp)
        alts = shown
        altIndex = if (shown.size > 1) 1 else 0
        invalidate()
    }

    private fun commit() {
        val k = active
        main.removeCallbacks(longPress); main.removeCallbacks(repeat); main.removeCallbacks(globeLong)
        val chosen = if (alts.isNotEmpty()) alts.getOrNull(altIndex) else null
        val wasCursor = cursorMode
        active = null; alts = emptyList(); cursorMode = false; activePointer = -1
        invalidate()
        if (k == null) return
        when (val kind = k.kind) {
            is Kind.Ch -> listener?.onKeyText(chosen ?: display(kind.s))
            Kind.Space -> if (!wasCursor) listener?.onKeySpace()
            Kind.Ret -> listener?.onKeyReturn()
            is Kind.ModeKey -> mode = kind.to
            Kind.Globe -> listener?.onKeyGlobe()
            else -> {}
        }
    }

    fun cancel() {
        main.removeCallbacks(longPress); main.removeCallbacks(repeat); main.removeCallbacks(globeLong)
        active = null; alts = emptyList(); cursorMode = false; activePointer = -1
        invalidate()
    }

    companion object {
        /** Long-press alternatives, Polish letters first. */
        val ALTERNATES = mapOf(
            "a" to listOf("ą", "à", "á"), "c" to listOf("ć", "č", "ç"), "e" to listOf("ę", "é", "è"), "l" to listOf("ł"),
            "n" to listOf("ń", "ñ"), "o" to listOf("ó", "ö", "ô"), "s" to listOf("ś", "š", "ß"), "z" to listOf("ż", "ź", "ž"),
            "u" to listOf("ü", "ú"), "." to listOf("…", "?", "!"), "," to listOf(";", ":"), "-" to listOf("–", "—"),
            "\"" to listOf("„", "”", "“"), "'" to listOf("’", "‘"), "?" to listOf("¿"), "!" to listOf("¡"), "zł" to listOf("€", "$"),
        )
    }
}

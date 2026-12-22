package app.glos

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.view.View
import kotlin.math.max
import kotlin.math.sin

/** The Glosay logo (three bars). At rest it is the logo; while you speak the bars follow your voice. */
class LogoBars(context: Context) : View(context) {
    private val dp = resources.displayMetrics.density
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND; strokeWidth = 4.2f * dp; color = 0xFFFFFFFF.toInt() }
    private val rest = floatArrayOf(0.45f, 0.95f, 0.65f)
    private val now = rest.copyOf()
    private var mode = Mode.LOGO
    private var t = 0f

    enum class Mode { LOGO, LISTENING, WORKING }

    fun setMode(m: Mode, color: Int) {
        mode = m
        paint.color = color
        if (m == Mode.LOGO) rest.copyInto(now)
        invalidate()
    }

    /** Voice level 0..1 while listening. */
    fun level(l: Float) {
        if (mode != Mode.LISTENING) return
        t += 0.9f
        for (i in now.indices) {
            val wobble = 0.55f + 0.45f * sin(t + i * 1.7f)
            now[i] = max(0.22f, (0.25f + l * 1.2f * wobble).coerceAtMost(1f))
        }
        invalidate()
    }

    override fun onDraw(c: Canvas) {
        super.onDraw(c)
        if (mode == Mode.WORKING) {
            t += 0.25f
            for (i in now.indices) now[i] = 0.35f + 0.3f * (1 + sin(t - i * 0.9f)) / 2f
            postInvalidateOnAnimation()
        }
        val cx = width / 2f
        val cy = height / 2f
        val gap = 8.5f * dp
        val maxH = height * 0.5f
        for (i in 0..2) {
            val x = cx + (i - 1) * gap
            val h = now[i] * maxH / 2f
            c.drawLine(x, cy - h, x, cy + h, paint)
        }
    }
}

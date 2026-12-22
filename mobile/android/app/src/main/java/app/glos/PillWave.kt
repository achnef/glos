package app.glos

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.os.SystemClock
import android.view.View

/**
 * The sound wave in the listening pill: the newest microphone levels scroll from right to left.
 * While Glosay writes, the bars sweep gently instead. Same look on every Glosay device.
 */
class PillWave(context: Context) : View(context) {
    private val dp = resources.displayMetrics.density
    private val bars = 17
    private val levels = FloatArray(bars)
    private var working = false
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND; strokeWidth = 3f * dp }

    var color: Int
        get() = paint.color
        set(v) { paint.color = v; invalidate() }

    fun push(level: Float) {
        System.arraycopy(levels, 1, levels, 0, bars - 1)
        // Speech sits low on the meter; lift it so the wave visibly moves.
        levels[bars - 1] = (level * 2.2f).coerceIn(0f, 1f)
        invalidate()
    }

    fun setWorking(on: Boolean) {
        working = on
        if (!on) levels.fill(0f)
        invalidate()
    }

    fun reset() { levels.fill(0f); working = false; invalidate() }

    override fun onDraw(c: Canvas) {
        val gap = width.toFloat() / bars
        val mid = height / 2f
        val minH = 3f * dp
        val maxH = height - 4f * dp
        val t = SystemClock.uptimeMillis() / 180.0
        for (i in 0 until bars) {
            val l = if (working) (0.25 + 0.2 * kotlin.math.sin(t - i * 0.55)).toFloat() else levels[i]
            val h = (minH + (maxH - minH) * l) / 2f
            val x = gap * i + gap / 2f
            c.drawLine(x, mid - h, x, mid + h, paint)
        }
        if (working) postInvalidateOnAnimation()
    }
}

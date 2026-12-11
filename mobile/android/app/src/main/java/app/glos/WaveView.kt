package app.glos

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.util.AttributeSet
import android.view.View
import kotlin.math.max

/** Live voice level drawn as bars on both sides of the microphone button. */
class WaveView(context: Context, attrs: AttributeSet?) : View(context, attrs) {
    private val levels = FloatArray(12)
    private var active = false
    private val dp = resources.displayMetrics.density
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeCap = Paint.Cap.ROUND
        strokeWidth = 4f * dp
    }

    fun setActive(on: Boolean) {
        active = on
        levels.fill(0f)
        invalidate()
    }

    fun push(level: Float) {
        System.arraycopy(levels, 0, levels, 1, levels.size - 1)
        levels[0] = level
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        paint.color = context.getColor(if (active) R.color.accent else R.color.ink_faint)
        val cx = width / 2f
        val cy = height / 2f
        val hole = 64f * dp
        val step = 11f * dp
        val maxH = height * 0.42f
        for (i in levels.indices) {
            val h = max(2f * dp, levels[i] * maxH)
            val dx = hole + i * step
            if (cx - dx < 6 * dp) break
            canvas.drawLine(cx - dx, cy - h, cx - dx, cy + h, paint)
            canvas.drawLine(cx + dx, cy - h, cx + dx, cy + h, paint)
        }
    }
}

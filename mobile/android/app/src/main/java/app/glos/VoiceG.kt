package app.glos

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.os.SystemClock
import android.util.AttributeSet
import android.view.View
import kotlin.math.min

/**
 * The Glosay mark: an open G with the voice as a dot inside.
 * At rest it is the logo; while you speak the dot swells with your voice; while Glosay writes the G spins.
 */
class VoiceG @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    enum class Mode { LOGO, LISTENING, WRITING }

    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND }
    private val dot = Paint(Paint.ANTI_ALIAS_FLAG)
    private val box = RectF()
    private var mode = Mode.LOGO
    private var level = 0f

    fun setMode(m: Mode, ringColor: Int, dotColor: Int = ringColor) {
        mode = m
        level = 0f
        ring.color = ringColor
        dot.color = dotColor
        invalidate()
    }

    /** Microphone level 0..1 while listening. */
    fun push(l: Float) {
        if (mode != Mode.LISTENING) return
        // Speech sits low on the meter; lift it so the dot visibly moves, and ease so it doesn't flicker.
        val target = (l * 2.2f).coerceIn(0f, 1f)
        level += (target - level) * 0.6f
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val s = min(width, height).toFloat()
        val cx = width / 2f
        val cy = height / 2f
        val r = s * 0.26f
        ring.strokeWidth = s * (if (mode == Mode.LISTENING) 0.08f else 0.098f)
        box.set(cx - r, cy - r, cx + r, cy + r)
        // From three o'clock round to half past one: the gap makes the ring a G.
        val turn = if (mode == Mode.WRITING) (SystemClock.uptimeMillis() % 1100L) / 1100f * 360f else 0f
        canvas.drawArc(box, turn, 315f, false, ring)
        if (mode == Mode.WRITING) {
            if (isShown) postInvalidateOnAnimation()
        } else {
            canvas.drawCircle(cx, cy, s * (if (mode == Mode.LISTENING) 0.08f + 0.085f * level else 0.095f), dot)
        }
    }
}

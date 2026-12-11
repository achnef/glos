package app.glos

import android.Manifest
import android.accessibilityservice.AccessibilityService
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import java.util.concurrent.Executors

/**
 * The Głos bubble: floats above whatever keyboard you use (Gboard, Samsung…) whenever a text field is open.
 * Hold it and speak, or tap to start and tap to stop. The text goes straight into the field.
 * Like Wispr Flow on Android, this runs as an accessibility service so it can see the focused field and insert text.
 */
class BubbleService : AccessibilityService() {
    private enum class State { IDLE, RECORDING, WORKING }

    private lateinit var prefs: Prefs
    private lateinit var wm: WindowManager
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()

    private var root: LinearLayout? = null
    private lateinit var params: WindowManager.LayoutParams
    private lateinit var bubble: FrameLayout
    private lateinit var icon: LogoBars
    private lateinit var label: TextView
    private var shown = false
    private var builtSize = 0
    private var keyboardTopY = 0
    // dragging
    private var downRawX = 0f
    private var downRawY = 0f
    private var startX = 0
    private var startY = 0
    private var dragging = false
    private val pendingStart = Runnable { if (state == State.IDLE && !dragging) start() }

    private var state = State.IDLE
    private var tapMode = false
    private var pressAt = 0L
    private var recorder: Recorder? = null
    private var target: AccessibilityNodeInfo? = null
    private var targetPackage: String? = null
    private var job = 0

    private val dp get() = resources.displayMetrics.density
    private val hideLabel = Runnable { if (state == State.IDLE) label.visibility = View.GONE }
    private val autoStop = Runnable { if (state == State.RECORDING) finish() }

    override fun onServiceConnected() {
        super.onServiceConnected()
        prefs = Prefs(this)
        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        buildBubble()
        refresh()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (state != State.IDLE) return
        if (builtSize != prefs.bubbleSize) {
            root?.let { try { wm.removeView(it) } catch (_: Exception) {} }
            shown = false
            buildBubble()
        }
        refresh()
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        recorder?.stop()
        recorder = null
        main.removeCallbacksAndMessages(null)
        worker.shutdownNow()
        root?.let { try { wm.removeView(it) } catch (_: Exception) {} }
        super.onDestroy()
    }

    // ---------- bubble view ----------

    private fun buildBubble() {
        builtSize = prefs.bubbleSize
        val size = (prefs.bubbleSize * dp).toInt()
        bubble = FrameLayout(this).apply {
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(getColor(R.color.brand)) }
            elevation = 8 * dp
            contentDescription = getString(R.string.bubble_desc)
        }
        icon = LogoBars(this)
        bubble.addView(icon, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))

        label = TextView(this).apply {
            setTextColor(0xFFFFFFFF.toInt())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            maxWidth = (240 * dp).toInt()
            setPadding((14 * dp).toInt(), (8 * dp).toInt(), (14 * dp).toInt(), (8 * dp).toInt())
            background = GradientDrawable().apply { cornerRadius = 18 * dp; setColor(0xF00B1020.toInt()) }
            visibility = View.GONE
            setOnClickListener { labelAction?.invoke() }
        }

        root = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(label, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { marginEnd = (8 * dp).toInt() })
            addView(bubble, LinearLayout.LayoutParams(size, size))
            visibility = View.GONE
        }

        params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.END
            x = (12 * dp).toInt()
            y = (300 * dp).toInt()
        }
        bubble.setOnTouchListener { v, e -> onTouch(v, e) }
        try { wm.addView(root, params) } catch (_: Exception) {}
    }

    /** Shows the bubble just above the on-screen keyboard while an editable field has focus. */
    private fun refresh() {
        val r = root ?: return
        val ime = try { windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD } } catch (_: Exception) { null }
        val focus = try { findFocus(AccessibilityNodeInfo.FOCUS_INPUT) } catch (_: Exception) { null }
        val usable = prefs.bubbleEnabled && ime != null && focus != null && focus.isEditable && !isPassword(focus)
        if (usable) {
            val b = Rect()
            ime!!.getBoundsInScreen(b)
            val screenH = resources.displayMetrics.heightPixels
            val aboveKeyboard = (screenH - b.top).coerceAtLeast(0) + (10 * dp).toInt()
            params.y = aboveKeyboard + prefs.bubbleLift
            applySide()
            keyboardTopY = aboveKeyboard
            if (!shown) { r.visibility = View.VISIBLE; shown = true }
            try { wm.updateViewLayout(r, params) } catch (_: Exception) {}
        } else if (shown) {
            r.visibility = View.GONE
            shown = false
        }
    }

    // ---------- dictation ----------

    /**
     * Touch on the bubble: hold to talk, tap to start and tap to stop, or drag to move it.
     * Recording starts a moment after the finger lands, so a drag never turns on the microphone.
     */
    private fun onTouch(v: View, e: MotionEvent): Boolean {
        val slop = 10 * dp
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downRawX = e.rawX; downRawY = e.rawY
                startX = params.x; startY = params.y
                dragging = false
                when (state) {
                    State.RECORDING -> if (tapMode) finish()
                    State.WORKING -> {}
                    State.IDLE -> { pressAt = SystemClock.elapsedRealtime(); tapMode = false; main.postDelayed(pendingStart, 160) }
                }
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = e.rawX - downRawX
                val dy = e.rawY - downRawY
                if (!dragging && state == State.IDLE && (kotlin.math.abs(dx) > slop || kotlin.math.abs(dy) > slop)) {
                    dragging = true
                    main.removeCallbacks(pendingStart)
                    label.visibility = View.GONE
                    // Work in left-edge coordinates while dragging.
                    val screenW = resources.displayMetrics.widthPixels
                    val rootW = root?.width ?: bubble.width
                    if (params.gravity and Gravity.END == Gravity.END) startX = screenW - params.x - rootW
                    params.gravity = Gravity.BOTTOM or Gravity.START
                }
                if (dragging) {
                    val screenW = resources.displayMetrics.widthPixels
                    val screenH = resources.displayMetrics.heightPixels
                    params.x = (startX + dx).toInt().coerceIn(0, screenW - bubble.width)
                    params.y = (startY - dy).toInt().coerceIn(keyboardTopY, screenH - bubble.height * 2)
                    try { wm.updateViewLayout(root, params) } catch (_: Exception) {}
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                main.removeCallbacks(pendingStart)
                if (dragging) {
                    dragging = false
                    snapToEdge()
                    return true
                }
                val quick = SystemClock.elapsedRealtime() - pressAt < 350
                if (state == State.IDLE && e.actionMasked == MotionEvent.ACTION_UP && quick) {
                    // Released before the microphone started: a tap. Start and keep listening until the next tap.
                    start()
                    if (state == State.RECORDING) { tapMode = true; say(getString(R.string.kb_tap_to_finish)) }
                } else if (state == State.RECORDING && !tapMode) {
                    if (quick && e.actionMasked == MotionEvent.ACTION_UP) {
                        tapMode = true
                        say(getString(R.string.kb_tap_to_finish))
                    } else finish()
                }
                if (e.actionMasked == MotionEvent.ACTION_UP) v.performClick()
            }
        }
        return true
    }

    /** After a drag the bubble glides to the nearest screen edge and remembers the spot. */
    private fun snapToEdge() {
        val screenW = resources.displayMetrics.widthPixels
        val margin = (12 * dp).toInt()
        val left = params.x + bubble.width / 2 < screenW / 2
        val target = if (left) margin else screenW - bubble.width - margin
        prefs.bubbleLeft = left
        prefs.bubbleLift = (params.y - keyboardTopY).coerceAtLeast(0)
        android.animation.ValueAnimator.ofInt(params.x, target).apply {
            duration = 220
            addUpdateListener {
                params.x = it.animatedValue as Int
                try { wm.updateViewLayout(root, params) } catch (_: Exception) {}
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    applySide()
                    try { wm.updateViewLayout(root, params) } catch (_: Exception) {}
                }
            })
            start()
        }
    }

    /** Anchors the bubble to the left or right edge; the status label always sits on the inner side. */
    private fun applySide() {
        val r = root ?: return
        val left = prefs.bubbleLeft
        params.gravity = Gravity.BOTTOM or (if (left) Gravity.START else Gravity.END)
        params.x = (12 * dp).toInt()
        val wantLabelFirst = !left
        val labelFirst = r.indexOfChild(label) == 0
        if (wantLabelFirst != labelFirst) {
            r.removeView(label)
            val lp = LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT)
            if (left) { lp.marginStart = (8 * dp).toInt(); r.addView(label, lp) } else { lp.marginEnd = (8 * dp).toInt(); r.addView(label, 0, lp) }
        }
    }

    private fun start() {
        if (prefs.accessCode.isBlank()) { say(getString(R.string.kb_need_code), ::openApp); return }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            say(getString(R.string.kb_need_mic), ::openApp); return
        }
        target = try { findFocus(AccessibilityNodeInfo.FOCUS_INPUT) } catch (_: Exception) { null }
        targetPackage = target?.packageName?.toString()
        goForeground()
        val r = Recorder { level -> main.post { if (state == State.RECORDING) pulse(level) } }
        if (!r.start()) { leaveForeground(); flash(getString(R.string.kb_mic_busy)); return }
        recorder = r
        state = State.RECORDING
        setBubble(recording = true)
        say(getString(R.string.kb_listening))
        if (prefs.haptics) bubble.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        main.postDelayed(autoStop, 110_000L)
    }

    private fun finish() {
        main.removeCallbacks(autoStop)
        val r = recorder ?: return
        val pcm = r.stop()
        val peak = r.peak
        recorder = null
        leaveForeground()
        setBubble(recording = false)
        if (prefs.haptics) bubble.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        if (Wav.durationMs(pcm.size) < 350) { state = State.IDLE; flash(getString(R.string.kb_too_short)); return }
        if (peak < 0.03f) { state = State.IDLE; flash(getString(R.string.kb_nothing_heard)); return }
        state = State.WORKING
        icon.setMode(LogoBars.Mode.WORKING, 0xFFFFFFFF.toInt())
        say(getString(R.string.kb_writing))
        val myJob = ++job
        val pkg = targetPackage
        worker.execute {
            val result = Dictation.run(this, prefs, pcm, pkg)
            main.post { if (myJob == job) deliver(result) }
        }
    }

    private fun deliver(result: Result<String>) {
        state = State.IDLE
        icon.setMode(LogoBars.Mode.LOGO, 0xFFFFFFFF.toInt())
        result.onSuccess { text ->
            if (text.isBlank()) { flash(getString(R.string.kb_nothing_heard)); return }
            if (insert(text)) {
                val n = TextRules.wordCount(text)
                prefs.wordsTotal = prefs.wordsTotal + n
                flash(resources.getQuantityString(R.plurals.kb_done_words, n, n))
            } else {
                (getSystemService(CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Głos", text))
                flash(getString(R.string.kb_copied), 4000)
            }
        }.onFailure { e ->
            when ((e as? CloudError)?.kind ?: CloudError.Kind.SERVER) {
                CloudError.Kind.NO_CODE -> say(getString(R.string.kb_need_code), ::openApp)
                CloudError.Kind.BAD_CODE -> say(getString(R.string.kb_bad_code), ::openApp)
                CloudError.Kind.TOO_LONG -> flash(getString(R.string.kb_too_long))
                CloudError.Kind.LIMIT -> flash(getString(R.string.kb_limit))
                CloudError.Kind.NETWORK -> flash(getString(R.string.kb_offline))
                CloudError.Kind.SERVER -> flash(getString(R.string.kb_server_error))
            }
        }
        refresh()
    }

    /** Puts the text at the cursor of the field that was focused when you started speaking. */
    private fun insert(text: String): Boolean {
        val node = (target ?: findFocus(AccessibilityNodeInfo.FOCUS_INPUT)) ?: return false
        try { node.refresh() } catch (_: Exception) {}
        if (!node.isEditable) return false
        val current = if (Build.VERSION.SDK_INT >= 26 && node.isShowingHintText) "" else node.text?.toString() ?: ""
        var s = node.textSelectionStart
        var e = node.textSelectionEnd
        if (s < 0 || e < 0 || s > current.length || e > current.length) { s = current.length; e = current.length }
        if (s > e) { val t = s; s = e; e = t }
        val before = current.substring(0, s)
        val piece = TextRules.withLeadingSpace(before, text)
        val updated = before + piece + current.substring(e)
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, updated) }
        if (node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) {
            val cursor = (before + piece).length
            node.performAction(
                AccessibilityNodeInfo.ACTION_SET_SELECTION,
                Bundle().apply {
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, cursor)
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, cursor)
                },
            )
            return true
        }
        // Some apps refuse SET_TEXT: paste instead.
        (getSystemService(CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Głos", piece))
        return node.performAction(AccessibilityNodeInfo.ACTION_PASTE)
    }

    // ---------- helpers ----------

    private var labelAction: (() -> Unit)? = null

    private fun say(text: String, action: (() -> Unit)? = null) {
        main.removeCallbacks(hideLabel)
        label.text = text
        labelAction = action
        label.visibility = View.VISIBLE
        if (!shown) { root?.visibility = View.VISIBLE; shown = true }
        if (action != null) main.postDelayed(hideLabel, 5000)
    }

    private fun flash(text: String, ms: Long = 2500) {
        say(text)
        main.postDelayed(hideLabel, ms)
    }

    private fun setBubble(recording: Boolean) {
        (bubble.background as GradientDrawable).apply {
            setColor(getColor(if (recording) R.color.mic_rec else R.color.brand))
            setStroke(if (recording) (3 * dp).toInt() else 0, getColor(R.color.accent))
        }
        icon.setMode(if (recording) LogoBars.Mode.LISTENING else LogoBars.Mode.LOGO, if (recording) getColor(R.color.accent) else 0xFFFFFFFF.toInt())
        if (!recording) { bubble.scaleX = 1f; bubble.scaleY = 1f }
    }

    private fun pulse(level: Float) {
        icon.level(level.coerceIn(0f, 1f))
        val s = 1f + level.coerceIn(0f, 1f) * 0.12f
        bubble.animate().scaleX(s).scaleY(s).setDuration(90).start()
    }

    private fun isPassword(n: AccessibilityNodeInfo): Boolean {
        if (n.isPassword) return true
        val v = n.inputType and InputType.TYPE_MASK_VARIATION
        return v == InputType.TYPE_TEXT_VARIATION_PASSWORD || v == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD ||
            v == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
    }

    private fun openApp() {
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Android shows the microphone notice while we listen; this keeps recording allowed over other apps. */
    private fun goForeground() {
        try {
            val nm = getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel("mic") == null) {
                nm.createNotificationChannel(NotificationChannel("mic", getString(R.string.notif_channel), NotificationManager.IMPORTANCE_LOW))
            }
            val n = Notification.Builder(this, "mic")
                .setSmallIcon(R.drawable.ic_mic)
                .setContentTitle(getString(R.string.notif_listening))
                .setOngoing(true)
                .build()
            if (Build.VERSION.SDK_INT >= 29) startForeground(7, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            else startForeground(7, n)
        } catch (_: Exception) {
            // Not fatal: accessibility services can usually record without it.
        }
    }

    private fun leaveForeground() {
        try { stopForeground(STOP_FOREGROUND_REMOVE) } catch (_: Exception) {}
    }
}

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
import android.content.res.Configuration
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
import androidx.compose.ui.graphics.toArgb
import java.util.concurrent.Executors

/**
 * The Glosay bubble: floats above whatever keyboard you use (Gboard, Samsung…) whenever a text field is open.
 * Tap it (or hold it) and speak: it grows, turns cobalt and its dot swells with your voice. Tap it again to finish.
 * Audio streams to Glosay Cloud while you speak, so the text lands right after you finish.
 * This runs as an accessibility service so it can see the focused field and insert text.
 */
class BubbleService : AccessibilityService() {
    private enum class State { IDLE, RECORDING, WORKING }

    private lateinit var prefs: Prefs
    private lateinit var wm: WindowManager
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    /** Streaming keys: on their own thread, so a slow one never holds up the recording's upload. */
    private val keys = Executors.newSingleThreadExecutor()
    private var streamRetried = false
    private var lastWarmAt = 0L

    private var root: LinearLayout? = null
    private lateinit var params: WindowManager.LayoutParams
    private lateinit var bubble: FrameLayout
    private lateinit var icon: VoiceG
    private lateinit var label: TextView
    private lateinit var row: LinearLayout
    private lateinit var cancelBtn: TextView
    private var stream: RealtimeStream? = null
    private var streamSent = 0
    private var streamGen = 0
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
    private val endTick = Runnable { if (state == State.IDLE) setBubble(State.IDLE) }
    private val autoStop = Runnable { if (state == State.RECORDING) finish() }
    private val streamTick = object : Runnable {
        override fun run() {
            if (state != State.RECORDING) return
            sendStreamAudio()
            main.postDelayed(this, 300)
        }
    }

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
        stream?.cancel()
        stream = null
        main.removeCallbacksAndMessages(null)
        worker.shutdownNow()
        keys.shutdownNow()
        root?.let { try { wm.removeView(it) } catch (_: Exception) {} }
        super.onDestroy()
    }

    // ---------- bubble view ----------

    private fun buildBubble() {
        builtSize = prefs.bubbleSize
        val size = (prefs.bubbleSize * dp).toInt()
        bubble = FrameLayout(this).apply {
            elevation = 4 * dp
            contentDescription = getString(R.string.bubble_desc)
            // Screen readers click instead of touching: same as a tap.
            isClickable = true
            accessibilityDelegate = object : View.AccessibilityDelegate() {
                override fun performAccessibilityAction(host: View, action: Int, args: Bundle?): Boolean {
                    if (action != AccessibilityNodeInfo.ACTION_CLICK) return super.performAccessibilityAction(host, action, args)
                    when (state) {
                        State.IDLE -> { start(); if (state == State.RECORDING) tapMode = true }
                        State.RECORDING -> finish()
                        State.WORKING -> {}
                    }
                    return true
                }
            }
        }
        icon = VoiceG(this)
        bubble.addView(icon, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))

        label = TextView(this).apply {
            setTextColor(getColor(R.color.ink))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            maxWidth = minOf((260 * dp).toInt(), resources.displayMetrics.widthPixels - (32 * dp).toInt())
            setPadding((14 * dp).toInt(), (8 * dp).toInt(), (14 * dp).toInt(), (8 * dp).toInt())
            background = GradientDrawable().apply { cornerRadius = Tokens.Radius.lg.value * dp; setColor(getColor(R.color.surface_raised)); setStroke((1 * dp).toInt(), getColor(R.color.line)) }
            elevation = 4 * dp
            visibility = View.GONE
            setOnClickListener { labelAction?.invoke() }
        }

        // Beside the bubble while you speak: throws the recording away.
        cancelBtn = TextView(this).apply {
            text = getString(R.string.kb_cancel)
            gravity = Gravity.CENTER
            maxLines = 1
            minHeight = (44 * dp).toInt()
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTextColor(getColor(R.color.ink))
            setPadding((16 * dp).toInt(), 0, (16 * dp).toInt(), 0)
            background = GradientDrawable().apply { cornerRadius = 999 * dp; setColor(getColor(R.color.surface_raised)); setStroke((1 * dp).toInt(), getColor(R.color.line_strong)) }
            elevation = 4 * dp
            contentDescription = getString(R.string.pill_cancel)
            visibility = View.GONE
            setOnClickListener { cancel() }
        }
        row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            clipToPadding = false
            clipChildren = false
            addView(cancelBtn, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { marginEnd = (10 * dp).toInt() })
            addView(bubble, LinearLayout.LayoutParams(size, size))
        }

        // Messages sit above the bubble, never beside it, so they always fit on screen.
        root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.END
            val pad = (6 * dp).toInt()
            setPadding(pad, pad, pad, pad) // room for the soft shadow
            addView(label, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { bottomMargin = (8 * dp).toInt() })
            addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT))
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
        setBubble(State.IDLE)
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
            if (!shown) { r.visibility = View.VISIBLE; shown = true; warm() }
            try { wm.updateViewLayout(r, params) } catch (_: Exception) {}
        } else if (shown) {
            r.visibility = View.GONE
            shown = false
        }
    }

    /** Gets the sign-in and streaming key ready while the bubble is on screen, so the first words come sooner. */
    private fun warm() {
        val now = SystemClock.elapsedRealtime()
        if ((lastWarmAt != 0L && now - lastWarmAt < 5 * 60_000L) || !Account(this).ready()) return
        lastWarmAt = now
        keys.execute { Dictation.warm(this, prefs) }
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
                    State.RECORDING -> if (tapMode) { pressAt = 0L; finish() }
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
                    if (state == State.RECORDING) tapMode = true
                } else if (state == State.RECORDING && !tapMode) {
                    if (quick && e.actionMasked == MotionEvent.ACTION_UP) tapMode = true else finish()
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

    /** Anchors the bubble to the left or right edge; messages line up with it above. */
    private fun applySide() {
        val r = root ?: return
        val left = prefs.bubbleLeft
        params.gravity = Gravity.BOTTOM or (if (left) Gravity.START else Gravity.END)
        params.x = (6 * dp).toInt()
        r.gravity = if (left) Gravity.START else Gravity.END
        // The bubble stays at the screen edge; Cancel opens towards the middle.
        row.layoutDirection = if (left) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR
    }

    private fun start() {
        if (!Account(this).ready()) { say(getString(R.string.kb_need_code), ::openApp); return }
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
        setBubble(State.RECORDING)
        label.visibility = View.GONE
        if (prefs.haptics) bubble.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        main.postDelayed(autoStop, 110_000L)
        startStream()
    }

    // ---------- streaming (same engine as the Glosay keyboard) ----------

    private fun startStream(fresh: Boolean = false) {
        val gen = ++streamGen
        streamRetried = fresh
        stream?.cancel(); stream = null; streamSent = 0
        val lang = prefs.speechLanguage
        keys.execute {
            val ticket = Dictation.realtimeTicket(this, prefs, fresh) ?: return@execute
            val vocab = Dictation.vocab(this)
            main.post {
                if (gen != streamGen || state != State.RECORDING) return@post
                val s = RealtimeStream(ticket, lang, vocab)
                s.open()
                stream = s
                sendStreamAudio()
                main.removeCallbacks(streamTick)
                main.postDelayed(streamTick, 300)
            }
        }
    }

    private fun sendStreamAudio() {
        val s = stream ?: return
        val r = recorder ?: return
        if (s.failed) { if (!streamRetried) startStream(fresh = true); return }
        val fresh = r.copyFrom(streamSent)
        streamSent += fresh.size
        s.append(fresh)
    }

    /** ✕: stops listening and throws the recording away. */
    private fun cancel() {
        if (state != State.RECORDING) return
        main.removeCallbacks(autoStop)
        main.removeCallbacks(streamTick)
        streamGen++
        stream?.cancel(); stream = null
        recorder?.stop(); recorder = null
        leaveForeground()
        state = State.IDLE
        setBubble(State.IDLE)
        flash(getString(R.string.pill_cancelled))
    }

    private fun finish() {
        main.removeCallbacks(autoStop)
        main.removeCallbacks(streamTick)
        val r = recorder ?: return
        val pcm = r.stop()
        val peak = r.peak
        recorder = null
        val st = stream
        val sent = minOf(streamSent, pcm.size)
        stream = null // keep it open for the final text
        streamGen++
        leaveForeground()
        if (prefs.haptics) bubble.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        if (Wav.durationMs(pcm.size) < 350) { st?.cancel(); state = State.IDLE; setBubble(State.IDLE); flash(getString(R.string.kb_too_short)); return }
        if (peak < 0.03f) { st?.cancel(); state = State.IDLE; setBubble(State.IDLE); flash(getString(R.string.kb_nothing_heard)); return }
        state = State.WORKING
        setBubble(State.WORKING)
        label.visibility = View.GONE
        val myJob = ++job
        val pkg = targetPackage
        worker.execute {
            // Streaming: the words are (almost) ready, only the cleanup is left. Otherwise send the recording.
            var result: Result<String>? = null
            if (st != null && !st.failed) {
                st.append(pcm.copyOfRange(sent, pcm.size))
                val t = st.end()?.trim()
                if (!t.isNullOrEmpty()) result = Dictation.run(this, prefs, pcm, pkg, durationMs = Wav.durationMs(pcm.size), streamedText = t)
            } else st?.cancel()
            val outcome = result ?: Dictation.run(this, prefs, pcm, pkg)
            main.post { if (myJob == job) deliver(outcome) }
        }
    }

    private fun deliver(result: Result<String>) {
        state = State.IDLE
        setBubble(State.IDLE)
        result.onSuccess { text ->
            if (text.isBlank()) { flash(getString(R.string.kb_nothing_heard)); return }
            if (insert(text)) {
                showTick()
                val n = TextRules.wordCount(text)
                prefs.wordsTotal = prefs.wordsTotal + n
                flash(resources.getQuantityString(R.plurals.kb_done_words, n, n))
            } else {
                (getSystemService(CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Glosay", text))
                flash(getString(R.string.kb_copied), 4000)
            }
        }.onFailure { e ->
            when ((e as? CloudError)?.kind ?: CloudError.Kind.SERVER) {
                CloudError.Kind.NO_CODE -> say(getString(R.string.kb_need_code), ::openApp)
                CloudError.Kind.BAD_CODE -> say(getString(R.string.kb_bad_code), ::openApp)
                CloudError.Kind.TOO_LONG -> flash(getString(R.string.kb_too_long))
                CloudError.Kind.LIMIT -> flash(getString(R.string.kb_limit))
                CloudError.Kind.BLOCKED -> say(CloudError.blockedText(this, e as CloudError), ::openAccountPage)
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
        val raw = node.text?.toString() ?: ""
        // An empty field often reports its placeholder (e.g. WhatsApp's "Wiadomość") as its text.
        val hint = if (Build.VERSION.SDK_INT >= 26) node.hintText?.toString() else null
        val showingHint = (Build.VERSION.SDK_INT >= 26 && node.isShowingHintText) || (hint != null && raw == hint)
        val current = if (showingHint) "" else raw
        var s = node.textSelectionStart
        var e = node.textSelectionEnd
        // Text with the cursor at the very start and no hint info: it may be a placeholder we can't
        // recognise, so paste at the cursor instead of rewriting the field.
        // WhatsApp (and some others) report the placeholder as text with no hint info at all, so there
        // we always paste at the cursor; the app then places the text correctly.
        val pkg = node.packageName?.toString() ?: ""
        val uncertain = current.isNotEmpty() && (s < 0 || e < 0 || (s == 0 && e == 0))
        if (!showingHint && (uncertain || pkg in PASTE_APPS)) return paste(node, text)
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
        return paste(node, piece)
    }

    /** Pastes at the cursor, then puts back whatever was on the clipboard before. */
    private fun paste(node: AccessibilityNodeInfo, text: String): Boolean {
        val cm = getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
        val previous = try { cm.primaryClip } catch (_: Exception) { null }
        val clip = ClipData.newPlainText("Glosay", text)
        // Keeps the dictated text out of the clipboard preview on Android 13+.
        if (Build.VERSION.SDK_INT >= 24) clip.description.extras = android.os.PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
        cm.setPrimaryClip(clip)
        val ok = node.performAction(AccessibilityNodeInfo.ACTION_PASTE)
        main.postDelayed({ try { if (previous != null) cm.setPrimaryClip(previous) } catch (_: Exception) {} }, 600)
        return ok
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

    /** Waiting: an ink circle with the G. Listening: larger and cobalt, with Cancel beside it. Writing: the G spins. */
    private fun setBubble(look: State) {
        main.removeCallbacks(endTick)
        val listening = look == State.RECORDING
        val ink = getColor(R.color.ink)
        val paper = getColor(R.color.surface)
        val onListen = getColor(R.color.kb_on_action)
        // The bubble is dark on light screens and light on dark ones, so its dot takes the opposite cobalt.
        val night = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val dot = if (night) Tokens.listen.light.toArgb() else Tokens.listen.dark.toArgb()
        bubble.background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(if (listening) getColor(R.color.listen) else ink) }
        val size = ((builtSize + if (listening) 20 else 0) * dp).toInt()
        bubble.layoutParams = (bubble.layoutParams as LinearLayout.LayoutParams).apply { width = size; height = size }
        bubble.contentDescription = getString(if (listening) R.string.pill_done else R.string.bubble_desc)
        bubble.foreground = null
        icon.visibility = View.VISIBLE
        cancelBtn.visibility = if (listening) View.VISIBLE else View.GONE
        when (look) {
            State.IDLE -> icon.setMode(VoiceG.Mode.LOGO, paper, dot)
            State.RECORDING -> icon.setMode(VoiceG.Mode.LISTENING, onListen)
            State.WORKING -> icon.setMode(VoiceG.Mode.WRITING, dot)
        }
    }

    /** The text landed: a tick for a moment, then the G again. */
    private fun showTick() {
        icon.visibility = View.INVISIBLE
        bubble.foreground = getDrawable(R.drawable.ic_check)?.mutate()?.apply { setTint(getColor(R.color.surface)) }
        bubble.foregroundGravity = Gravity.CENTER
        main.postDelayed(endTick, 1000)
    }

    private fun pulse(level: Float) = icon.push(level.coerceIn(0f, 1f))

    private fun isPassword(n: AccessibilityNodeInfo): Boolean {
        if (n.isPassword) return true
        val v = n.inputType and InputType.TYPE_MASK_VARIATION
        return v == InputType.TYPE_TEXT_VARIATION_PASSWORD || v == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD ||
            v == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
    }

    /** The website account page: why an account is blocked, contact, deletion. */
    private fun openAccountPage() {
        startActivity(Account.pageIntent(prefs).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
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

/** Apps whose message field reports its placeholder as real text: the bubble pastes there. */
private val PASTE_APPS = setOf("com.whatsapp", "com.whatsapp.w4b")

package app.glos

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.InputType
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.ImageView
import android.widget.TextView
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * The Głos keyboard: hold the microphone (or tap to start and tap to finish), speak, release.
 * Text goes into whatever field is focused, in any app: Messenger, WhatsApp, Gmail and so on.
 */
class GlosKeyboard : InputMethodService() {
    private enum class State { IDLE, RECORDING, WORKING }

    private lateinit var prefs: Prefs
    private val main = Handler(Looper.getMainLooper())
    private var worker: ExecutorService = Executors.newSingleThreadExecutor()
    private var recorder: Recorder? = null
    private var state = State.IDLE
    private var tapMode = false
    private var pressAt = 0L
    private var job = 0
    private var lastInserted: String? = null
    private var statusAction: (() -> Unit)? = null

    private var root: View? = null
    private lateinit var status: TextView
    private lateinit var langChip: TextView
    private lateinit var styleChip: TextView
    private lateinit var undoChip: TextView
    private lateinit var mic: View
    private lateinit var micIcon: ImageView
    private lateinit var wave: WaveView

    private val maxRecordingMs = 110_000L
    private val autoStop = Runnable { if (state == State.RECORDING) finish() }
    private val backToIdle = Runnable { if (state == State.IDLE) showIdle() }

    override fun onCreate() {
        super.onCreate()
        prefs = Prefs(this)
    }

    override fun onCreateInputView(): View {
        val v = layoutInflater.inflate(R.layout.keyboard, null)
        status = v.findViewById(R.id.status)
        langChip = v.findViewById(R.id.lang_chip)
        styleChip = v.findViewById(R.id.style_chip)
        undoChip = v.findViewById(R.id.undo_chip)
        mic = v.findViewById(R.id.mic)
        micIcon = v.findViewById(R.id.mic_icon)
        wave = v.findViewById(R.id.wave)

        status.setOnClickListener { statusAction?.invoke() }
        langChip.setOnClickListener {
            tap(it)
            prefs.language = when (prefs.language) { "auto" -> "pl"; "pl" -> "en"; else -> "auto" }
            updateChips()
        }
        undoChip.setOnClickListener { tap(it); undo() }

        mic.setOnTouchListener { view, e -> onMicTouch(view, e) }

        v.findViewById<View>(R.id.key_globe).apply {
            setOnClickListener { tap(it); nextKeyboard() }
            setOnLongClickListener { imm().showInputMethodPicker(); true }
        }
        v.findViewById<View>(R.id.key_comma).setOnClickListener { tap(it); typeChar(",") }
        v.findViewById<View>(R.id.key_period).setOnClickListener { tap(it); typeChar(".") }
        v.findViewById<View>(R.id.key_question).setOnClickListener { tap(it); typeChar("?") }
        v.findViewById<View>(R.id.key_space).setOnClickListener { tap(it); typeChar(" ") }
        v.findViewById<View>(R.id.key_enter).setOnClickListener { tap(it); enter() }
        v.findViewById<View>(R.id.key_backspace).setOnTouchListener(RepeatTouch { backspace() })

        root = v
        return v
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        if (root == null) return
        if (!restarting) lastInserted = null
        if (state == State.IDLE) showIdle()
        updateChips()
        // The globe key only makes sense when there is another keyboard to go to.
        root?.findViewById<View>(R.id.key_globe)?.visibility =
            if (Build.VERSION.SDK_INT >= 28 && !shouldOfferSwitchingToNextInputMethod()) View.GONE else View.VISIBLE
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        if (state == State.RECORDING) cancelRecording()
        super.onFinishInputView(finishingInput)
    }

    override fun onDestroy() {
        recorder?.stop()
        recorder = null
        worker.shutdownNow()
        main.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    // ---------- microphone ----------

    private fun onMicTouch(view: View, e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                when (state) {
                    State.RECORDING -> if (tapMode) finish()
                    State.WORKING -> {}
                    State.IDLE -> {
                        pressAt = SystemClock.elapsedRealtime()
                        tapMode = false
                        startRecording()
                    }
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (state == State.RECORDING && !tapMode) {
                    if (SystemClock.elapsedRealtime() - pressAt < 350 && e.actionMasked == MotionEvent.ACTION_UP) {
                        // A quick tap: keep listening until the next tap.
                        tapMode = true
                        setStatus(getString(R.string.kb_tap_to_finish))
                    } else {
                        finish()
                    }
                }
                if (e.actionMasked == MotionEvent.ACTION_UP) view.performClick()
            }
        }
        return true
    }

    private fun startRecording() {
        val info = currentInputEditorInfo
        if (info != null && isPassword(info.inputType)) {
            flash(getString(R.string.kb_password)); return
        }
        if (prefs.accessCode.isBlank()) {
            setStatus(getString(R.string.kb_need_code), ::openApp); return
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            setStatus(getString(R.string.kb_need_mic), ::openApp); return
        }
        val r = Recorder { level -> main.post { if (state == State.RECORDING) wave.push(level) } }
        if (!r.start()) {
            flash(getString(R.string.kb_mic_busy)); return
        }
        recorder = r
        state = State.RECORDING
        lastInserted = null
        undoChip.visibility = View.GONE
        main.removeCallbacks(backToIdle)
        mic.setBackgroundResource(R.drawable.mic_recording)
        micIcon.setImageResource(R.drawable.ic_stop)
        wave.setActive(true)
        setStatus(getString(R.string.kb_listening))
        mic.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        main.postDelayed(autoStop, maxRecordingMs)
    }

    private fun cancelRecording() {
        main.removeCallbacks(autoStop)
        recorder?.stop()
        recorder = null
        state = State.IDLE
        showIdle()
    }

    private fun finish() {
        main.removeCallbacks(autoStop)
        val r = recorder ?: return
        val pcm = r.stop()
        val peak = r.peak
        recorder = null
        wave.setActive(false)
        mic.setBackgroundResource(R.drawable.mic_idle)
        micIcon.setImageResource(R.drawable.ic_mic)
        mic.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)

        if (Wav.durationMs(pcm.size) < 350) {
            state = State.IDLE; flash(getString(R.string.kb_too_short)); return
        }
        if (peak < 0.03f) {
            state = State.IDLE; flash(getString(R.string.kb_nothing_heard)); return
        }

        state = State.WORKING
        setStatus(getString(R.string.kb_writing))
        mic.alpha = 0.55f
        val myJob = ++job
        val style = TextRules.styleFor(currentInputEditorInfo?.packageName)
        val client = CloudClient(prefs.serverUrl, prefs.accessCode)
        val language = prefs.language
        val rewrite = prefs.rewrite
        if (worker.isShutdown) worker = Executors.newSingleThreadExecutor()
        worker.execute {
            val result: Result<String> = try {
                val raw = client.transcribe(Wav.fromPcm16(pcm), language)
                val base = TextRules.basic(raw)
                val text = if (rewrite && base.isNotEmpty()) {
                    try {
                        TextRules.acceptRewrite(base, client.chat(TextRules.systemPrompt(style), base))
                    } catch (e: CloudError) {
                        if (e.kind == CloudError.Kind.BAD_CODE) throw e
                        base // rewrite is a bonus: keep the plain transcript if it fails
                    }
                } else base
                Result.success(text)
            } catch (e: CloudError) {
                Result.failure(e)
            } catch (e: Exception) {
                Result.failure(CloudError(CloudError.Kind.SERVER, e.message ?: "error"))
            }
            main.post { if (myJob == job) deliver(result) }
        }
    }

    private fun deliver(result: Result<String>) {
        state = State.IDLE
        mic.alpha = 1f
        result.onSuccess { text ->
            if (text.isBlank()) { flash(getString(R.string.kb_nothing_heard)); return }
            val ic = currentInputConnection
            if (ic == null) {
                copyToClipboard(text)
                flash(getString(R.string.kb_copied)); return
            }
            val toInsert = TextRules.withLeadingSpace(ic.getTextBeforeCursor(1, 0), text)
            ic.commitText(toInsert, 1)
            lastInserted = toInsert
            val words = TextRules.wordCount(text)
            prefs.wordsTotal = prefs.wordsTotal + words
            undoChip.visibility = View.VISIBLE
            flash(resources.getQuantityString(R.plurals.kb_done_words, words, words), 6000)
        }.onFailure { e ->
            val kind = (e as? CloudError)?.kind ?: CloudError.Kind.SERVER
            when (kind) {
                CloudError.Kind.NO_CODE -> setStatus(getString(R.string.kb_need_code), ::openApp)
                CloudError.Kind.BAD_CODE -> setStatus(getString(R.string.kb_bad_code), ::openApp)
                CloudError.Kind.TOO_LONG -> flash(getString(R.string.kb_too_long))
                CloudError.Kind.LIMIT -> flash(getString(R.string.kb_limit))
                CloudError.Kind.NETWORK -> flash(getString(R.string.kb_offline))
                CloudError.Kind.SERVER -> flash(getString(R.string.kb_server_error))
            }
        }
    }

    private fun undo() {
        val text = lastInserted ?: return
        val ic = currentInputConnection ?: return
        val before = ic.getTextBeforeCursor(text.length, 0)?.toString()
        if (before == text) ic.deleteSurroundingText(text.length, 0)
        lastInserted = null
        undoChip.visibility = View.GONE
        flash(getString(R.string.kb_undone))
    }

    // ---------- keys ----------

    private fun typeChar(s: String) {
        val ic = currentInputConnection ?: return
        lastInserted = null
        undoChip.visibility = View.GONE
        ic.commitText(s, 1)
    }

    private fun backspace() {
        val ic = currentInputConnection ?: return
        lastInserted = null
        undoChip.visibility = View.GONE
        val selected = ic.getSelectedText(0)
        if (!selected.isNullOrEmpty()) ic.commitText("", 1)
        else sendDownUpKeyEvents(KeyEvent.KEYCODE_DEL)
    }

    private fun enter() {
        val ic = currentInputConnection ?: return
        val info = currentInputEditorInfo
        val action = (info?.imeOptions ?: 0) and EditorInfo.IME_MASK_ACTION
        val noAction = (info?.imeOptions ?: 0) and EditorInfo.IME_FLAG_NO_ENTER_ACTION != 0
        val multiLine = (info?.inputType ?: 0) and InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0
        if (!noAction && !multiLine && action != EditorInfo.IME_ACTION_NONE && action != EditorInfo.IME_ACTION_UNSPECIFIED) {
            ic.performEditorAction(action)
        } else {
            sendDownUpKeyEvents(KeyEvent.KEYCODE_ENTER)
        }
    }

    private fun nextKeyboard() {
        val switched = if (Build.VERSION.SDK_INT >= 28) switchToNextInputMethod(false) else false
        if (!switched) imm().showInputMethodPicker()
    }

    // ---------- helpers ----------

    private fun showIdle() {
        statusAction = null
        mic.setBackgroundResource(R.drawable.mic_idle)
        micIcon.setImageResource(R.drawable.ic_mic)
        mic.alpha = 1f
        wave.setActive(false)
        status.text = if (prefs.accessCode.isBlank()) getString(R.string.kb_need_code) else getString(R.string.kb_hold_to_talk)
        if (prefs.accessCode.isBlank()) statusAction = ::openApp
    }

    private fun setStatus(text: String, action: (() -> Unit)? = null) {
        main.removeCallbacks(backToIdle)
        status.text = text
        statusAction = action
    }

    /** Shows a short message, then returns to the idle hint. */
    private fun flash(text: String, ms: Long = 2800) {
        setStatus(text)
        if (state == State.IDLE) {
            mic.setBackgroundResource(R.drawable.mic_idle)
            micIcon.setImageResource(R.drawable.ic_mic)
            mic.alpha = 1f
        }
        main.postDelayed(backToIdle, ms)
    }

    private fun updateChips() {
        langChip.text = when (prefs.language) { "pl" -> "PL"; "en" -> "EN"; else -> "PL+EN" }
        val style = TextRules.styleFor(currentInputEditorInfo?.packageName)
        styleChip.text = getString(
            when (style) {
                TextRules.Style.CHAT -> R.string.style_chat
                TextRules.Style.EMAIL -> R.string.style_email
                TextRules.Style.NOTES -> R.string.style_notes
                TextRules.Style.PROMPT -> R.string.style_prompt
                TextRules.Style.DEFAULT -> R.string.style_default
            },
        )
        styleChip.visibility = if (prefs.rewrite) View.VISIBLE else View.GONE
    }

    private fun isPassword(inputType: Int): Boolean {
        val cls = inputType and InputType.TYPE_MASK_CLASS
        val variation = inputType and InputType.TYPE_MASK_VARIATION
        return (cls == InputType.TYPE_CLASS_TEXT && (
            variation == InputType.TYPE_TEXT_VARIATION_PASSWORD ||
                variation == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD ||
                variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
            )) || (cls == InputType.TYPE_CLASS_NUMBER && variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD)
    }

    private fun openApp() {
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun copyToClipboard(text: String) {
        (getSystemService(CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Głos", text))
    }

    private fun imm() = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager

    private fun tap(v: View) {
        v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
    }

    /** Repeats an action while a key is held (backspace). */
    private inner class RepeatTouch(private val action: () -> Unit) : View.OnTouchListener {
        private var delay = 400L
        private val repeat = object : Runnable {
            override fun run() {
                action()
                delay = maxOf(40L, (delay * 0.8).toLong())
                main.postDelayed(this, delay)
            }
        }

        override fun onTouch(v: View, e: MotionEvent): Boolean {
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    v.isPressed = true
                    tap(v)
                    action()
                    delay = 400L
                    main.postDelayed(repeat, delay)
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    v.isPressed = false
                    main.removeCallbacks(repeat)
                    if (e.actionMasked == MotionEvent.ACTION_UP) v.performClick()
                }
            }
            return true
        }
    }
}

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
 * The Glosay keyboard: hold the microphone (or tap to start and tap to finish), speak, release.
 * Text goes into whatever field is focused, in any app: Messenger, WhatsApp, Gmail and so on.
 */
class GlosKeyboard : InputMethodService(), KeysView.Listener {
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
    private lateinit var doneMark: VoiceG
    private lateinit var keys: KeysView
    private lateinit var panel: View
    private lateinit var panelLabel: TextView
    private var shiftLock = false
    private var lastShiftTap = 0L
    private var lastSpaceAt = 0L
    private var releasedAt = 0L
    /** Whether the keyboard is on screen. A dictation that finishes while it is away is kept, not lost. */
    private var inputShown = false
    /** A finished dictation the keyboard could not insert yet (screen turned off), and when. */
    private var pendingText: String? = null
    private var pendingAt = 0L
    private var lastWarmAt = 0L

    // Live dictation: pieces cut at pauses while you speak, transcribed in the background.
    private val livePool: ExecutorService = Executors.newFixedThreadPool(2)
    private var liveCut = 0
    private var liveGen = 0
    private val liveParts = ArrayList<String?>()
    private val liveFutures = ArrayList<java.util.concurrent.Future<String?>>()
    // Streaming dictation (when Glosay Cloud has it on): audio goes to Mistral while you speak.
    private var stream: RealtimeStream? = null
    private var streamSent = 0
    /** A failed connection is tried once more, with a new key. */
    private var streamRetried = false

    private fun startStream(fresh: Boolean = false) {
        streamRetried = fresh
        val gen = liveGen
        val p = prefs
        val lang = p.speechLanguage
        livePool.execute {
            val ticket = Dictation.realtimeTicket(this, p, fresh) ?: return@execute
            val vocab = Dictation.vocab(this)
            main.post {
                if (gen != liveGen || state != State.RECORDING) return@post
                val s = RealtimeStream(ticket, lang, vocab)
                s.onText = { text ->
                    main.post {
                        if (gen == liveGen && state == State.RECORDING && text.isNotBlank()) {
                            val t = text.trim()
                            panelLabel.text = if (t.length > 90) "…" + t.takeLast(90) else t
                        }
                    }
                }
                s.open()
                stream = s
                streamSent = 0
                sendStreamAudio()
            }
        }
    }

    private fun sendStreamAudio() {
        val s = stream ?: return
        val r = recorder ?: return
        if (s.failed) return
        val fresh = r.copyFrom(streamSent)
        streamSent += fresh.size
        s.append(fresh)
    }

    private val liveTick = object : Runnable {
        override fun run() {
            val r = recorder ?: return
            if (state != State.RECORDING) return
            val st = stream
            if (st != null && !st.failed) {
                sendStreamAudio()
            } else if (st != null && !streamRetried && liveCut == 0) {
                stream = null
                startStream(fresh = true)
            } else if (liveFutures.size < 20) {
                val pending = r.copyFrom(liveCut)
                // Short dictations go to the cloud whole at release: more accurate than joined pieces.
                val off = if (liveCut > 0 || pending.size / 2 >= Wav.RATE * 15) Segmenter.cut(pending) else null
                if (off != null) {
                    val piece = pending.copyOfRange(0, off)
                    liveCut += off
                    val index = liveParts.size
                    val gen = liveGen
                    liveParts.add(null)
                    val p = prefs
                    liveFutures.add(livePool.submit<String?> {
                        val text = Dictation.transcribePiece(this@GlosKeyboard, p, piece)
                        main.post {
                            if (gen == liveGen && index < liveParts.size) {
                                liveParts[index] = text ?: ""
                                val partial = liveParts.filterNotNull().filter { it.isNotBlank() }.joinToString(" ")
                                if (partial.isNotBlank() && (state == State.RECORDING || state == State.WORKING)) {
                                    panelLabel.text = if (partial.length > 90) "…" + partial.takeLast(90) else partial
                                }
                            }
                        }
                        text
                    })
                }
            }
            main.postDelayed(this, 400)
        }
    }

    private fun resetLive() {
        liveGen++
        stream?.cancel()
        stream = null
        streamSent = 0
        main.removeCallbacks(liveTick)
        liveCut = 0
        liveParts.clear()
        liveFutures.clear()
    }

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
        doneMark = v.findViewById(R.id.done_mark)
        keys = v.findViewById(R.id.keys)
        panel = v.findViewById(R.id.panel)
        panelLabel = v.findViewById(R.id.panel_label)
        keys.listener = this
        v.findViewById<View>(R.id.cancel).setOnClickListener { tap(it); if (state == State.RECORDING) { cancelRecording(); flash(getString(R.string.kb_undone)) } }
        v.findViewById<View>(R.id.done).setOnClickListener { tap(it); if (state == State.RECORDING) finish() }

        status.setOnClickListener { statusAction?.invoke() }
        langChip.setOnClickListener {
            tap(it)
            // Automatic → each spoken language (forced) → automatic.
            val order = listOf("auto") + prefs.spokenLanguages
            prefs.language = order[(order.indexOf(prefs.language).coerceAtLeast(0) + 1) % order.size]
            updateChips()
        }
        undoChip.setOnClickListener { tap(it); undo() }

        mic.setOnTouchListener { view, e -> onMicTouch(view, e) }


        root = v
        return v
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        if (root == null) return
        inputShown = true
        if (!restarting) lastInserted = null
        if (state == State.IDLE) showIdle()
        showPending()
        updateChips()
        // The globe key only makes sense when there is another keyboard to go to.
        keys.showGlobe = !(Build.VERSION.SDK_INT >= 28 && !shouldOfferSwitchingToNextInputMethod())
        keys.mode = when ((info?.inputType ?: 0) and InputType.TYPE_MASK_CLASS) {
            InputType.TYPE_CLASS_NUMBER, InputType.TYPE_CLASS_PHONE, InputType.TYPE_CLASS_DATETIME -> KeysView.Mode.NUMBERS
            else -> KeysView.Mode.LETTERS
        }
        if (!restarting) shiftLock = false
        // Warm the connection as soon as the keyboard opens, so the first dictation is quick too.
        val now = SystemClock.elapsedRealtime()
        if (now - lastWarmAt > 20_000 && Account(this).ready()) {
            lastWarmAt = now
            val warmPrefs = prefs
            Thread { Dictation.warm(this, warmPrefs) }.start()
        }
        updateReturnKey()
        updateShift()
    }

    override fun onUpdateSelection(oldSelStart: Int, oldSelEnd: Int, newSelStart: Int, newSelEnd: Int, candidatesStart: Int, candidatesEnd: Int) {
        super.onUpdateSelection(oldSelStart, oldSelEnd, newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        if (root != null) updateShift()
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        inputShown = false
        // The screen turned off or the person left the field mid-dictation: finish and keep the text
        // (it used to be thrown away). It is offered again when the keyboard comes back.
        if (state == State.RECORDING) finish()
        if (root != null) keys.cancel()
        super.onFinishInputView(finishingInput)
    }

    override fun onDestroy() {
        recorder?.stop()
        recorder = null
        worker.shutdownNow()
        livePool.shutdownNow()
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
                        panelLabel.text = getString(R.string.kb_tap_done)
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
        if (!Account(this).ready()) {
            setStatus(getString(R.string.kb_need_code), ::openApp); return
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            setStatus(getString(R.string.kb_need_mic), ::openApp); return
        }
        val r = Recorder { level -> main.post { if (state == State.RECORDING) doneMark.push(level) } }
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
        setStatus("")
        showPanel(getString(R.string.kb_listening), working = false)
        val warmPrefs = prefs
        Thread { Dictation.warm(this, warmPrefs) }.start()
        resetLive()
        startStream()
        main.postDelayed(liveTick, 400)
        mic.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        main.postDelayed(autoStop, maxRecordingMs)
    }

    private fun cancelRecording() {
        main.removeCallbacks(autoStop)
        resetLive()
        recorder?.stop()
        recorder = null
        state = State.IDLE
        hidePanel()
        showIdle()
    }

    private fun finish() {
        main.removeCallbacks(autoStop)
        val r = recorder ?: return
        val pcm = r.stop()
        val peak = r.peak
        recorder = null
        val cut = minOf(liveCut, pcm.size)
        val futures = ArrayList(liveFutures)
        val st = stream
        val sent = minOf(streamSent, pcm.size)
        stream = null // keep it open for the final text
        resetLive()
        mic.setBackgroundResource(R.drawable.mic_idle)
        micIcon.setImageResource(R.drawable.ic_mic)
        mic.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)

        if (Wav.durationMs(pcm.size) < 350) {
            st?.cancel()
            hidePanel()
            state = State.IDLE; flash(getString(R.string.kb_too_short)); return
        }
        if (peak < 0.03f) {
            st?.cancel()
            hidePanel()
            state = State.IDLE; flash(getString(R.string.kb_nothing_heard)); return
        }

        state = State.WORKING
        releasedAt = SystemClock.elapsedRealtime()
        showPanel(getString(R.string.kb_writing), working = true)
        mic.alpha = 0.55f
        val myJob = ++job
        val pkg = currentInputEditorInfo?.packageName
        if (worker.isShutdown) worker = Executors.newSingleThreadExecutor()
        worker.execute {
            // Streaming: the words are (almost) ready; only the cleanup is left.
            if (st != null && !st.failed) {
                st.append(pcm.copyOfRange(sent, pcm.size))
                val t = st.end()?.trim()
                if (!t.isNullOrEmpty()) {
                    val result = Dictation.run(this, prefs, pcm, pkg, durationMs = Wav.durationMs(pcm.size), streamedText = t)
                    main.post { if (myJob == job) deliver(result) }
                    return@execute
                }
            }
            // Live dictation: earlier pieces are (mostly) done; send only the tail with their text.
            val parts = futures.map { f -> try { f.get(30, java.util.concurrent.TimeUnit.SECONDS) } catch (_: Exception) { null } }
            val result = if (futures.isNotEmpty() && parts.all { it != null }) {
                val prefix = parts.filterNotNull().filter { it.isNotBlank() }.joinToString(" ")
                Dictation.run(this, prefs, pcm.copyOfRange(cut, pcm.size), pkg, prefix = prefix, durationMs = Wav.durationMs(pcm.size))
            } else {
                Dictation.run(this, prefs, pcm, pkg)
            }
            main.post { if (myJob == job) deliver(result) }
        }
    }

    private fun deliver(result: Result<String>) {
        state = State.IDLE
        mic.alpha = 1f
        hidePanel()
        result.onSuccess { text ->
            if (text.isBlank()) { flash(getString(R.string.kb_nothing_heard)); return }
            if (!inputShown) {
                pendingText = text; pendingAt = SystemClock.elapsedRealtime()
                copyToClipboard(text)
                return
            }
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
            // Release-to-text time, so testers can see and report how fast it is.
            val secs = String.format(java.util.Locale.US, "%.1f s", (SystemClock.elapsedRealtime() - releasedAt) / 1000.0)
            flash(resources.getQuantityString(R.plurals.kb_done_words, words, words) + " · " + secs, 5000)
            updateShift()
        }.onFailure { e ->
            val kind = (e as? CloudError)?.kind ?: CloudError.Kind.SERVER
            when (kind) {
                CloudError.Kind.NO_CODE -> setStatus(getString(R.string.kb_need_code), ::openApp)
                CloudError.Kind.BAD_CODE -> setStatus(getString(R.string.kb_bad_code), ::openApp)
                CloudError.Kind.TOO_LONG -> flash(getString(R.string.kb_too_long))
                CloudError.Kind.LIMIT -> flash(getString(R.string.kb_limit))
                CloudError.Kind.BLOCKED -> setStatus(CloudError.blockedText(this, e as CloudError), ::openAccountPage)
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

    // ---------- panel ----------

    private fun showPanel(label: String, working: Boolean) {
        panelLabel.text = label
        doneMark.setMode(if (working) VoiceG.Mode.WRITING else VoiceG.Mode.LISTENING, getColor(R.color.kb_on_action))
        panel.findViewById<View>(R.id.cancel).visibility = if (working) View.GONE else View.VISIBLE
        panel.findViewById<View>(R.id.done).isEnabled = !working
        if (panel.visibility != View.VISIBLE) {
            keys.cancel()
            panel.alpha = 0f
            panel.visibility = View.VISIBLE
            panel.animate().alpha(1f).setDuration(140).start()
        }
    }

    private fun hidePanel() {
        if (panel.visibility != View.VISIBLE) return
        panel.animate().alpha(0f).setDuration(140).withEndAction { panel.visibility = View.GONE }.start()
    }

    // ---------- keys (KeysView.Listener) ----------

    override fun onKeyFeedback(v: View) = tap(v)

    override fun onKeyText(s: String) {
        typeChar(s)
        if (keys.mode != KeysView.Mode.LETTERS && s == "'") keys.mode = KeysView.Mode.LETTERS
        updateShift()
    }

    override fun onKeyDelete() { backspace(); updateShift() }

    override fun onKeySpace() {
        val ic = currentInputConnection ?: return
        val before = ic.getTextBeforeCursor(2, 0)?.toString() ?: ""
        val now = SystemClock.elapsedRealtime()
        // Double space types a period.
        if (now - lastSpaceAt < 400 && before.length == 2 && before[1] == ' ' && before[0].isLetterOrDigit()) {
            ic.deleteSurroundingText(1, 0)
            typeChar(". ")
            lastSpaceAt = 0
        } else {
            typeChar(" ")
            lastSpaceAt = now
        }
        if (keys.mode != KeysView.Mode.LETTERS) keys.mode = KeysView.Mode.LETTERS
        updateShift()
    }

    override fun onKeyReturn() { enter(); updateShift() }

    override fun onKeyShift() {
        val now = SystemClock.elapsedRealtime()
        when {
            shiftLock -> { shiftLock = false; keys.shift = KeysView.Shift.OFF }
            now - lastShiftTap < 300 && keys.shift == KeysView.Shift.ON -> { shiftLock = true; keys.shift = KeysView.Shift.LOCKED }
            keys.shift == KeysView.Shift.OFF -> keys.shift = KeysView.Shift.ON
            else -> keys.shift = KeysView.Shift.OFF
        }
        lastShiftTap = now
    }

    override fun onKeyCursor(offset: Int) {
        val code = if (offset < 0) KeyEvent.KEYCODE_DPAD_LEFT else KeyEvent.KEYCODE_DPAD_RIGHT
        repeat(kotlin.math.abs(offset)) { sendDownUpKeyEvents(code) }
    }

    override fun onKeyGlobe() = nextKeyboard()
    override fun onKeyGlobeLong() = imm().showInputMethodPicker()

    /** Capitals at the start of sentences, using the field's own rules. */
    private fun updateShift() {
        if (shiftLock) { keys.shift = KeysView.Shift.LOCKED; return }
        val info = currentInputEditorInfo
        val ic = currentInputConnection
        val caps = if (info != null && ic != null && info.inputType != InputType.TYPE_NULL) ic.getCursorCapsMode(info.inputType) != 0 else false
        keys.shift = if (caps) KeysView.Shift.ON else KeysView.Shift.OFF
    }

    private fun updateReturnKey() {
        val info = currentInputEditorInfo
        val noAction = (info?.imeOptions ?: 0) and EditorInfo.IME_FLAG_NO_ENTER_ACTION != 0
        val multiLine = (info?.inputType ?: 0) and InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0
        val action = (info?.imeOptions ?: 0) and EditorInfo.IME_MASK_ACTION
        val label = if (noAction || multiLine) null else when (action) {
            EditorInfo.IME_ACTION_SEND -> UIText.pick(this, "Wyślij", "Send")
            EditorInfo.IME_ACTION_GO -> UIText.pick(this, "Idź", "Go")
            EditorInfo.IME_ACTION_SEARCH -> UIText.pick(this, "Szukaj", "Search")
            EditorInfo.IME_ACTION_DONE -> UIText.pick(this, "Gotowe", "Done")
            EditorInfo.IME_ACTION_NEXT -> UIText.pick(this, "Dalej", "Next")
            else -> null
        }
        keys.returnLabel = label
        keys.returnProminent = label != null && action != EditorInfo.IME_ACTION_NEXT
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
        status.text = if (!Account(this).ready()) getString(R.string.kb_need_code) else ""
        if (!Account(this).ready()) statusAction = ::openApp
    }

    /** Offers a dictation that finished while the keyboard was away (kept for 10 minutes). */
    private fun showPending() {
        val text = pendingText ?: return
        if (SystemClock.elapsedRealtime() - pendingAt > 600_000) { pendingText = null; return }
        if (state != State.IDLE) return
        setStatus(UIText.pick(this, "Ostatnie dyktowanie czeka · stuknij, by wstawić", "Your last dictation is ready · tap to insert")) {
            pendingText = null
            val ic = currentInputConnection ?: return@setStatus
            val toInsert = TextRules.withLeadingSpace(ic.getTextBeforeCursor(1, 0), text)
            ic.commitText(toInsert, 1)
            lastInserted = toInsert
            undoChip.visibility = View.VISIBLE
            flash(UIText.pick(this, "Wstawiono", "Inserted"))
        }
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
        langChip.text = if (prefs.language == "auto") "Auto" else prefs.language.uppercase()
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

    /** The website account page: why an account is blocked, contact, deletion. */
    private fun openAccountPage() {
        startActivity(Account.pageIntent(prefs).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun openApp() {
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun copyToClipboard(text: String) {
        (getSystemService(CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Glosay", text))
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

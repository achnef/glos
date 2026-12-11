package app.glos

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.Editable
import android.text.TextWatcher
import android.view.View
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.RadioGroup
import android.widget.Switch
import android.widget.TextView

/** Setup: turn the keyboard on, allow the microphone, add the access code, try it out. */
class MainActivity : Activity() {
    private lateinit var prefs: Prefs
    private val main = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)
        prefs = Prefs(this)

        findViewById<Button>(R.id.enable_btn).setOnClickListener { showDisclosure() }
        findViewById<Button>(R.id.kb_btn).setOnClickListener {
            startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
        }
        findViewById<Button>(R.id.choose_btn).setOnClickListener { imm().showInputMethodPicker() }
        findViewById<Button>(R.id.mic_btn).setOnClickListener { askMic() }

        val code = findViewById<EditText>(R.id.code_input)
        code.setText(prefs.accessCode)
        code.addTextChangedListener(watch { prefs.accessCode = it; refresh() })

        val server = findViewById<EditText>(R.id.server_input)
        server.setText(prefs.serverUrl)
        server.addTextChangedListener(watch { prefs.serverUrl = it })
        findViewById<TextView>(R.id.server_toggle).setOnClickListener {
            val box = findViewById<View>(R.id.server_box)
            box.visibility = if (box.visibility == View.VISIBLE) View.GONE else View.VISIBLE
        }
        findViewById<Button>(R.id.check_btn).setOnClickListener { checkCode() }

        val lang = findViewById<RadioGroup>(R.id.lang_group)
        lang.check(
            when (prefs.language) { "pl" -> R.id.lang_pl; "en" -> R.id.lang_en; else -> R.id.lang_auto },
        )
        lang.setOnCheckedChangeListener { _, id ->
            prefs.language = when (id) { R.id.lang_pl -> "pl"; R.id.lang_en -> "en"; else -> "auto" }
        }
        val rewrite = findViewById<Switch>(R.id.rewrite_switch)
        rewrite.isChecked = prefs.rewrite
        rewrite.setOnCheckedChangeListener { _, on -> prefs.rewrite = on }
    }

    override fun onResume() {
        super.onResume()
        refresh()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) refresh() // the keyboard picker is a dialog over this screen
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        refresh()
    }

    private fun refresh() {
        val bubble = bubbleEnabled()
        val keyboard = Settings.Secure.getString(contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD)
            ?.startsWith("$packageName/") == true
        val mic = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        val hasCode = prefs.accessCode.isNotBlank()

        step(R.id.step1_state, R.id.enable_btn, bubble || keyboard, true)
        step(R.id.step3_state, R.id.mic_btn, mic, true)
        findViewById<TextView>(R.id.step4_state).apply {
            text = if (hasCode) "✓" else "3"
            setBackgroundResource(if (hasCode) R.drawable.step_done else R.drawable.step_todo)
        }
        val ready = (bubble || keyboard) && mic && hasCode
        findViewById<TextView>(R.id.ready_text).setText(if (ready) R.string.setup_ready2 else R.string.setup_not_ready2)
        val words = prefs.wordsTotal
        findViewById<TextView>(R.id.words_text).apply {
            visibility = if (words > 0) View.VISIBLE else View.GONE
            text = resources.getQuantityString(R.plurals.words_total, words.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(), words)
        }
    }

    private fun step(stateId: Int, buttonId: Int, done: Boolean, available: Boolean) {
        val badge = findViewById<TextView>(stateId)
        badge.text = if (done) "✓" else badge.tag?.toString() ?: ""
        badge.setBackgroundResource(if (done) R.drawable.step_done else R.drawable.step_todo)
        findViewById<Button>(buttonId).apply {
            visibility = if (done) View.GONE else View.VISIBLE
            isEnabled = available
            alpha = if (available) 1f else 0.45f
        }
    }

    private fun bubbleEnabled(): Boolean {
        val enabled = Settings.Secure.getString(contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        val me = ComponentName(this, BubbleService::class.java)
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == me }
    }

    /** Google Play requires a clear explanation before sending people to turn on an accessibility service. */
    private fun showDisclosure() {
        AlertDialog.Builder(this)
            .setTitle(R.string.disclosure_title)
            .setMessage(R.string.disclosure_text)
            .setPositiveButton(R.string.disclosure_ok) { _, _ ->
                startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            }
            .setNegativeButton(R.string.disclosure_cancel, null)
            .show()
    }

    private fun askMic() {
        val canAsk = !prefs.askedMic || shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO)
        if (canAsk) {
            prefs.askedMic = true
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 1)
        } else {
            // Denied for good: only system settings can turn it back on.
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
        }
    }

    private fun checkCode() {
        val result = findViewById<TextView>(R.id.check_result)
        val button = findViewById<Button>(R.id.check_btn)
        button.isEnabled = false
        result.setText(R.string.check_running)
        val client = CloudClient(prefs.serverUrl, prefs.accessCode)
        Thread {
            val msg = try {
                getString(R.string.check_ok, client.check())
            } catch (e: CloudError) {
                getString(
                    when (e.kind) {
                        CloudError.Kind.NO_CODE -> R.string.check_no_code
                        CloudError.Kind.BAD_CODE -> R.string.check_bad_code
                        CloudError.Kind.NETWORK -> R.string.check_offline
                        else -> R.string.check_server
                    },
                )
            } catch (e: Exception) {
                getString(R.string.check_server)
            }
            main.post {
                if (!isFinishing) {
                    result.text = msg
                    button.isEnabled = true
                }
            }
        }.start()
    }

    private fun imm() = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager

    private fun watch(onChange: (String) -> Unit) = object : TextWatcher {
        override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
        override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
        override fun afterTextChanged(s: Editable?) = onChange(s?.toString()?.trim() ?: "")
    }
}

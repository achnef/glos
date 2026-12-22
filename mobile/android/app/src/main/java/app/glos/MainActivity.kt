package app.glos

import android.Manifest
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.mutableIntStateOf

/** The Glosay app: home dashboard, dictionary, styles and settings. Dictation itself happens in the bubble. */
class MainActivity : ComponentActivity() {
    private val tick = mutableIntStateOf(0)
    lateinit var prefs: Prefs
    lateinit var data: GlosData
    lateinit var account: Account
    val main = android.os.Handler(android.os.Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        prefs = Prefs(this)
        data = GlosData(this)
        account = Account(this)
        handleLogin(intent)
        syncInBackground()
        setContent { GlosTheme { GlosApp(this, tick.intValue) } }
    }

    override fun onResume() { super.onResume(); tick.intValue++ }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) tick.intValue++
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        tick.intValue++
    }

    fun refresh() { tick.intValue++ }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleLogin(intent)
    }

    /** glos://auth#access_token=… from the website login (Google, Apple or email). */
    private fun handleLogin(intent: Intent?) {
        val uri = intent?.data ?: return
        if (uri.scheme != "glos" || uri.host != "auth") return
        val fragment = uri.encodedFragment ?: return
        background { account.fromRedirect(fragment); account.sync(data) }
    }

    fun syncInBackground() { if (account.signedIn) background { account.sync(data) } }

    /** Runs network work off the main thread, then refreshes the screens. */
    fun background(work: () -> Unit) {
        Thread {
            try { work() } catch (_: Exception) {}
            main.post { refresh() }
        }.start()
    }

    // ---- setup state ----
    fun bubbleEnabled(): Boolean {
        val enabled = Settings.Secure.getString(contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        val me = ComponentName(this, BubbleService::class.java)
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == me }
    }

    fun keyboardActive(): Boolean =
        Settings.Secure.getString(contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD)?.startsWith("$packageName/") == true

    /** Glosay is switched on in the keyboard list (it may still not be the keyboard in use). */
    fun keyboardEnabled(): Boolean =
        (getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager).enabledInputMethodList.any { it.packageName == packageName }

    fun micAllowed(): Boolean = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    // ---- actions ----
    fun openAccessibility() = startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
    fun openKeyboardSettings() = startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
    fun pickKeyboard() = (getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager).showInputMethodPicker()
    fun openAppSettings() = startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))

    fun askMic() {
        val canAsk = !prefs.askedMic || shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO)
        if (canAsk) {
            prefs.askedMic = true
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 1)
        } else openAppSettings() // denied for good: only system settings can turn it back on
    }

    fun t(pl: String, en: String): String = UIText.pick(this, pl, en)
}

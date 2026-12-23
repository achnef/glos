package app.glos

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.UUID

/**
 * "Transcribe with Glosay" in the share sheet: a voice message (WhatsApp, Telegram, Signal), a recording, an
 * audio file or a video (its sound) becomes text, with a readable clean-up, translation, Copy and Save to Notes. Nothing is kept on the server.
 */
class TranscribeActivity : ComponentActivity() {
    private sealed interface Phase {
        data object Loading : Phase
        data class Failed(val message: String) : Phase
        data object Done : Phase
    }

    private var phase by mutableStateOf<Phase>(Phase.Loading)
    private var result by mutableStateOf<CloudClient.SharedTranscript?>(null)
    private var translation by mutableStateOf<String?>(null)
    private var translatedTo by mutableStateOf<String?>(null)
    private var showOriginal by mutableStateOf(false)
    private var translating by mutableStateOf(false)
    private val main = android.os.Handler(android.os.Looper.getMainLooper())

    private val shown: String
        get() {
            if (translation != null && !showOriginal) return translation!!
            val r = result ?: return ""
            return if (showOriginal) r.text else r.best
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { GlosTheme { Screen() } }
        val uri = sharedUri(intent)
        val link = if (uri == null) sharedLink(intent) else null
        when {
            uri != null -> start(uri)
            link != null -> startLink(link)
            else -> phase = Phase.Failed(t("Tu nie ma nagrania do przepisania.", "There’s no recording here to transcribe."))
        }
    }

    private fun t(pl: String, en: String) = UIText.pick(this, pl, en)

    @Suppress("DEPRECATION")
    private fun sharedUri(i: Intent?): Uri? = when {
        i == null -> null
        Build.VERSION.SDK_INT >= 33 -> i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else -> i.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
    } ?: i?.data

    /** The first web link in shared text ("Listen: https://…"). */
    private fun sharedLink(i: Intent?): String? =
        i?.getStringExtra(Intent.EXTRA_TEXT)?.let { Regex("https?://[^\\s<>\"']+").find(it)?.value }

    private fun startLink(link: String) {
        val account = Account(this)
        if (!account.ready()) {
            phase = Phase.Failed(t("Najpierw zaloguj się w aplikacji Głosay.", "Sign in to the Glosay app first."))
            return
        }
        Thread {
            val next: Phase = try {
                val r = CloudClient(Prefs(this).serverUrl, account.bearer()).transcribeSharedLink(link, Dictation.vocab(this))
                if (r.text.isBlank()) Phase.Failed(t("Nie usłyszałem tu żadnych słów.", "I couldn’t hear any words in this."))
                else { main.post { result = r }; Phase.Done }
            } catch (e: CloudError) {
                val m = e.message.orEmpty()
                Phase.Failed(when {
                    e.kind == CloudError.Kind.SERVER && m.endsWith("422") -> t(
                        "Linków z YouTube, TikToka, Instagrama i podobnych serwisów nie da się przepisać. Udostępnij link do pliku audio lub wideo.",
                        "Links from YouTube, TikTok, Instagram and similar sites can’t be transcribed. Share a link to an audio or video file.")
                    e.kind == CloudError.Kind.SERVER && (m.endsWith("415") || m.endsWith("400")) -> t(
                        "Nie udało się pobrać nagrania z tego linku. Musi to być publiczny link do pliku audio lub wideo.",
                        "Couldn’t get a recording from this link. It must be a public link to an audio or video file.")
                    else -> message(e)
                })
            } catch (_: Exception) {
                Phase.Failed(t("Głosay Cloud nie odpowiedział. Spróbuj ponownie.", "Glosay Cloud didn’t respond. Try again."))
            }
            main.post { phase = next }
        }.start()
    }

    private fun start(uri: Uri) {
        val account = Account(this)
        if (!account.ready()) {
            phase = Phase.Failed(t("Najpierw zaloguj się w aplikacji Głosay.", "Sign in to the Glosay app first."))
            return
        }
        Thread {
            val next: Phase = try {
                var name = "audio"
                var size = -1L
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        c.getString(0)?.let { name = it }
                        if (!c.isNull(1)) size = c.getLong(1)
                    }
                }
                var mime = contentResolver.getType(uri) ?: intent.type ?: ""
                val bytes: ByteArray
                if (mime.startsWith("video/")) {
                    // Only the sound goes to the server: copied out of the video without re-encoding.
                    if (size > MAX_VIDEO_BYTES) throw CloudError(CloudError.Kind.TOO_LONG, "too long")
                    val audio = AudioFromVideo.extract(this, uri, MAX_BYTES)
                    bytes = audio.bytes
                    name = name.substringBeforeLast('.') + "." + audio.extension
                    mime = audio.mimeType
                } else {
                    if (size > MAX_BYTES) throw CloudError(CloudError.Kind.TOO_LONG, "too long")
                    bytes = contentResolver.openInputStream(uri)?.use { input ->
                        val out = java.io.ByteArrayOutputStream()
                        val buf = ByteArray(64 * 1024)
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            out.write(buf, 0, n)
                            if (out.size() > MAX_BYTES) throw CloudError(CloudError.Kind.TOO_LONG, "too long")
                        }
                        out.toByteArray()
                    } ?: throw java.io.IOException("unreadable")
                }
                val r = CloudClient(Prefs(this).serverUrl, account.bearer()).transcribeShared(bytes, name, mime, Dictation.vocab(this))
                if (r.text.isBlank()) Phase.Failed(t("Nie usłyszałem tu żadnych słów.", "I couldn’t hear any words in this."))
                else { main.post { result = r }; Phase.Done }
            } catch (e: CloudError) {
                Phase.Failed(message(e))
            } catch (_: AudioFromVideo.NoSound) {
                Phase.Failed(t("Nie usłyszałem tu żadnych słów.", "I couldn’t hear any words in this."))
            } catch (_: Exception) {
                Phase.Failed(t("Nie udało się otworzyć tego nagrania.", "Couldn’t open this recording."))
            }
            main.post { phase = next }
        }.start()
    }

    private fun message(e: CloudError): String = when (e.kind) {
        CloudError.Kind.NO_CODE, CloudError.Kind.BAD_CODE -> t("Najpierw zaloguj się w aplikacji Głosay.", "Sign in to the Glosay app first.")
        CloudError.Kind.TOO_LONG -> t("To nagranie jest za długie (do około 30 minut wiadomości głosowej).", "This recording is too long (up to about 30 minutes of voice message).")
        CloudError.Kind.LIMIT -> CloudClient.shortfall(e)?.let { (est, left) ->
            t("To nagranie ma około $est słów, a zostało Ci $left.", "This recording is about $est words, but you have $left words left.")
        } ?: t("Limit słów wykorzystany. Szczegóły w aplikacji Głosay.", "Word limit reached. Details in the Glosay app.")
        CloudError.Kind.BLOCKED -> CloudError.blockedText(this, e)
        CloudError.Kind.NETWORK -> t("Brak połączenia z internetem.", "No internet connection.")
        CloudError.Kind.SERVER ->
            if (e.message?.endsWith("415") == true) t("Tego formatu nie da się przepisać.", "This format can’t be transcribed.")
            else t("Głosay Cloud nie odpowiedział. Spróbuj ponownie.", "Glosay Cloud didn’t respond. Try again.")
    }

    private fun translate(lang: String) {
        val r = result ?: return
        if (translating) return
        translating = true
        Thread {
            val out = try {
                Result.success(CloudClient(Prefs(this).serverUrl, Account(this).bearer()).translateShared(r.best, lang))
            } catch (e: Exception) { Result.failure(e) }
            main.post {
                translating = false
                out.onSuccess { translation = it; translatedTo = lang; showOriginal = false }
                out.onFailure { e -> toast((e as? CloudError)?.let { message(it) } ?: t("Nie udało się przetłumaczyć.", "Couldn’t translate.")) }
            }
        }.start()
    }

    private fun copy() {
        (getSystemService(CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Glosay", shown))
        // Android 13+ shows its own "Copied" note.
        if (Build.VERSION.SDK_INT < 33) toast(t("Skopiowano", "Copied"))
    }

    private fun saveNote() {
        val data = GlosData(this)
        data.saveNote(UUID.randomUUID().toString(), shown)
        toast(t("Zapisano w Notatkach", "Saved to Notes"))
        val account = Account(this)
        // Signed in: the note reaches the other devices now; otherwise the app syncs it when it next opens.
        if (account.signedIn) Thread { try { account.syncNotes(data) } catch (_: Exception) {} }.start()
    }

    private fun toast(text: String) = Toast.makeText(this, text, Toast.LENGTH_SHORT).show()

    /** Languages to translate into: the app's language first, then the person's other languages. */
    private fun targets(): List<String> =
        (listOf(UIText.language(this)) + Prefs(this).spokenLanguages).distinct().filter { it != result?.language }

    @Composable
    private fun Screen() {
        val ui = UIText.language(this)
        Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).windowInsetsPadding(WindowInsets.safeDrawing)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = { finish() }) { Text(t("Zamknij", "Close"), fontSize = 17.sp) }
                Spacer(Modifier.weight(1f))
                Text(t("Przepisz nagranie", "Transcribe"), style = MaterialTheme.typography.titleMedium)
                Spacer(Modifier.weight(1f))
                Spacer(Modifier.size(72.dp))
            }
            when (val p = phase) {
                Phase.Loading -> Centered {
                    CircularProgressIndicator(color = MaterialTheme.colorScheme.tertiary)
                    Spacer(Modifier.height(14.dp))
                    Text(t("Przepisuję…", "Transcribing…"), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                is Phase.Failed -> Centered {
                    Text(p.message, textAlign = TextAlign.Center, modifier = Modifier.padding(horizontal = 32.dp))
                }
                Phase.Done -> Column(Modifier.weight(1f).padding(16.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (result?.clean != null || translation != null) {
                            Toggle(translatedTo?.let { Languages.name(it, ui) } ?: t("Czytelnie", "Readable"), !showOriginal) { showOriginal = false }
                            Toggle(t("Oryginał", "Original"), showOriginal) { showOriginal = true }
                        }
                        Spacer(Modifier.weight(1f))
                        Box {
                            var menu by remember { mutableStateOf(false) }
                            if (translating) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.tertiary)
                            else TextButton(onClick = { menu = true }) { Text(t("Przetłumacz", "Translate"), fontWeight = FontWeight.SemiBold) }
                            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                                targets().forEach { lang ->
                                    DropdownMenuItem(text = { Text(Languages.name(lang, ui)) }, onClick = { menu = false; translate(lang) })
                                }
                            }
                        }
                    }
                    if (result?.truncated == true) {
                        Text(t("Zatrzymano na limicie słów.", "Stopped at your word limit."), fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Spacer(Modifier.height(8.dp))
                    Box(
                        Modifier.weight(1f).fillMaxWidth()
                            .background(MaterialTheme.colorScheme.surfaceVariant, RoundedCornerShape(Tokens.Radius.lg))
                            .verticalScroll(rememberScrollState()).padding(16.dp),
                    ) {
                        SelectionContainer { Text(shown, fontSize = 17.sp, lineHeight = 24.sp) }
                    }
                    Spacer(Modifier.height(12.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Button(onClick = { copy() }, modifier = Modifier.weight(1f).height(48.dp)) { Text(t("Kopiuj", "Copy")) }
                        OutlinedButton(onClick = { saveNote() }, modifier = Modifier.weight(1f).height(48.dp)) { Text(t("Do notatek", "To Notes")) }
                    }
                }
            }
        }
    }

    @Composable
    private fun Toggle(label: String, on: Boolean, onClick: () -> Unit) {
        TextButton(onClick = onClick) {
            Text(
                label,
                fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                color = if (on) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }

    @Composable
    private fun Centered(content: @Composable () -> Unit) {
        Column(Modifier.fillMaxSize().padding(24.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
            content()
        }
    }

    companion object {
        /** Vercel's request limit; about 30 minutes of WhatsApp voice message. */
        const val MAX_BYTES = 4_000_000
        /** Videos are read from the phone, not uploaded whole; only their sound must fit [MAX_BYTES]. */
        const val MAX_VIDEO_BYTES = 500_000_000L
    }
}

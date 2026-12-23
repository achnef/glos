package app.glos

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import android.content.Intent
import android.text.format.DateUtils
import java.util.UUID

/** Scratchpad: notes you type or dictate, with AI clean-up, synced to your account. */
@Composable
fun NotesScreen(a: MainActivity, tick: Int, onEditing: (Boolean) -> Unit) {
    val t = a::t
    var notes by remember { mutableStateOf(a.data.notes()) }
    var open by remember { mutableStateOf<String?>(null) }
    var dictateNew by remember { mutableStateOf(false) }
    LaunchedEffect(tick, open) { notes = a.data.notes() }

    val id = open
    if (id != null) {
        DisposableEffect(id) { onEditing(true); onDispose { onEditing(false) } }
        NoteEditor(a, id, dictateNew) { open = null; dictateNew = false; notes = a.data.notes() }
        return
    }

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 12.dp, top = 20.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(t("Notatki", "Notes"), style = MaterialTheme.typography.headlineMedium, modifier = Modifier.weight(1f))
                if (a.account.signedIn) TextButton(onClick = { a.syncInBackground() }) { Text(t("Synchronizuj", "Sync")) }
                IconButton(onClick = { open = UUID.randomUUID().toString() }) { Text("+", fontSize = 28.sp, color = MaterialTheme.colorScheme.onSurface) }
            }
            if (notes.isEmpty()) {
                Column(Modifier.fillMaxSize().padding(40.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(painterResource(R.drawable.ic_note), null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(64.dp))
                    Text(t("Nie masz jeszcze notatek", "Your notes will appear here"), style = MaterialTheme.typography.headlineSmall, modifier = Modifier.padding(top = 12.dp))
                    Text(
                        t("Stuknij +, żeby pisać, albo mikrofon, żeby mówić.", "Tap + to type, or the mic to speak."),
                        color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 6.dp),
                    )
                }
            } else {
                LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 96.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    items(notes, key = { it.id }) { n ->
                        val rest = n.text.lines().drop(1).joinToString(" ").trim()
                        Column(
                            Modifier.fillMaxWidth().clip(RoundedCornerShape(Tokens.Radius.lg)).background(MaterialTheme.colorScheme.surfaceContainer)
                                .clickable { open = n.id }.padding(20.dp),
                        ) {
                            Text(n.title.ifBlank { t("Nowa notatka", "New note") }, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (rest.isNotEmpty()) Text(rest, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp))
                            Text(
                                DateUtils.getRelativeTimeSpanString((n.updated * 1000).toLong()).toString(),
                                style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 6.dp),
                            )
                        }
                    }
                }
            }
        }
        Box(
            Modifier.align(Alignment.BottomEnd).padding(20.dp).size(64.dp).shadow(10.dp, CircleShape).clip(CircleShape)
                .background(MaterialTheme.colorScheme.onSurface).clickable { dictateNew = true; open = UUID.randomUUID().toString() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(painterResource(R.drawable.ic_mic), t("Nowa notatka głosowa", "New voice note"), tint = MaterialTheme.colorScheme.surface, modifier = Modifier.size(28.dp))
        }
    }
}

private enum class NoteState { IDLE, LISTENING, WORKING }

@Composable
private fun NoteEditor(a: MainActivity, id: String, dictateNow: Boolean, onClose: () -> Unit) {
    val t = a::t
    val clip = LocalClipboardManager.current
    var text by remember { mutableStateOf(a.data.allNotes().firstOrNull { it.id == id && !it.deleted }?.text ?: "") }
    var state by remember { mutableStateOf(NoteState.IDLE) }
    var working by remember { mutableStateOf("") }
    var message by remember { mutableStateOf<String?>(null) }
    var undo by remember { mutableStateOf<String?>(null) }
    var menu by remember { mutableStateOf(false) }
    var more by remember { mutableStateOf(false) }
    var recorder by remember { mutableStateOf<Recorder?>(null) }
    val levels = remember { mutableStateListOf<Float>().apply { repeat(28) { add(0f) } } }
    var level by remember { mutableFloatStateOf(0f) }

    fun save(v: String) {
        text = v
        if (v.isNotBlank()) a.data.saveNote(id, v)
    }

    fun close() {
        recorder?.stop(); recorder = null
        if (text.isBlank() && a.data.notes().any { it.id == id }) a.data.deleteNote(id)
        a.syncInBackground()
        onClose()
    }

    fun flash(m: String) {
        message = m
        a.main.postDelayed({ if (message == m) message = null }, 3000)
    }

    fun start() {
        if (!a.account.ready()) { flash(t("Zaloguj się na karcie Konto, by dyktować.", "Sign in on the Account tab to dictate.")); return }
        if (!a.micAllowed()) { a.askMic(); return }
        val r = Recorder { l -> a.main.post { level = l } }
        if (!r.start()) { flash(t("Mikrofon jest zajęty.", "The microphone is busy.")); return }
        recorder = r
        state = NoteState.LISTENING
        Thread { Dictation.warm(a, a.prefs) }.start()
    }

    fun stop(keep: Boolean) {
        val r = recorder ?: return
        recorder = null
        val pcm = r.stop()
        if (!keep) { state = NoteState.IDLE; return }
        if (Wav.durationMs(pcm.size) < 350 || r.peak < 0.03f) { state = NoteState.IDLE; flash(t("Nic nie usłyszałem.", "Didn’t hear anything.")); return }
        state = NoteState.WORKING
        working = t("Piszę…", "Writing…")
        Thread {
            val res = Dictation.run(a, a.prefs, pcm, null, styleOverride = TextRules.Style.NOTES, keepHistory = false)
            a.main.post {
                state = NoteState.IDLE
                res.onSuccess { s ->
                    if (s.isNotBlank()) {
                        val sep = if (text.isEmpty() || text.endsWith("\n")) "" else "\n"
                        save(text + sep + s)
                        a.prefs.wordsTotal = a.prefs.wordsTotal + TextRules.wordCount(s)
                    }
                }.onFailure { e ->
                    if ((e as? CloudError)?.kind == CloudError.Kind.LIMIT) flash(t("Limit słów wykorzystany. Szczegóły: Ustawienia → Twój plan.", "Word limit reached. Details: Settings → Your plan."))
                    else if (e is CloudError && e.kind == CloudError.Kind.BLOCKED) flash(CloudError.blockedText(a, e))
                    else flash(t("Głosay Cloud nie odpowiedział.", "Glosay Cloud didn’t respond."))
                }
            }
        }.start()
    }

    fun ai(label: String, prompt: String) {
        val before = text
        state = NoteState.WORKING
        working = label
        Thread {
            var limited = false
            var blocked: CloudError? = null
            val out = try {
                CloudClient(a.prefs.serverUrl, Account(a).bearer()).chat(prompt, before).substringAfter("</think>").trim()
            } catch (e: CloudError) { limited = e.kind == CloudError.Kind.LIMIT; if (e.kind == CloudError.Kind.BLOCKED) blocked = e; null } catch (_: Exception) { null }
            a.main.post {
                state = NoteState.IDLE
                val b = blocked
                if (b != null) flash(CloudError.blockedText(a, b))
                else if (limited) flash(t("Dzienny limit funkcji AI wykorzystany. Spróbuj jutro.", "Daily AI limit used. Try again tomorrow."))
                else if (out.isNullOrBlank()) flash(t("Nie udało się. Spróbuj ponownie.", "That didn’t work. Try again."))
                else if (text == before) { undo = before; save(out) }
            }
        }.start()
    }

    LaunchedEffect(Unit) { if (dictateNow) start() }
    LaunchedEffect(level, state) {
        if (state == NoteState.LISTENING) { levels.removeAt(levels.size - 1); levels.add(0, level) }
    }
    BackHandler { close() }

    val rules = " Keep the original language unless asked to translate. Keep every fact, name and number. Reply with the result only, no comments."
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.navigationBars.union(WindowInsets.ime))) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = { close() }) { Text("‹ " + t("Notatki", "Notes"), fontSize = 17.sp) }
            Spacer(Modifier.weight(1f))
            Box {
                IconButton(onClick = { menu = true }, enabled = text.isNotBlank() && state == NoteState.IDLE) {
                    Icon(painterResource(R.drawable.ic_sparkle), t("AI", "AI"), tint = MaterialTheme.colorScheme.onSurface)
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    listOf(
                        Triple(t("Uporządkuj", "Tidy up"), t("Porządkuję…", "Tidying…"), "Clean up this note: fix grammar, punctuation and paragraphs, remove repetition and filler.$rules"),
                        Triple(t("Lista punktów", "Bullet points"), t("Robię listę…", "Making a list…"), "Turn this note into a clear bullet list (use '• '), grouping related points.$rules"),
                        Triple(t("Streść", "Summarize"), t("Streszczam…", "Summarizing…"), "Summarize this note in a few short sentences.$rules"),
                        Triple(t("Przetłumacz PL ↔ EN", "Translate PL ↔ EN"), t("Tłumaczę…", "Translating…"), "If the text is Polish, translate it to natural English; otherwise translate it to natural Polish. Keep the formatting. Reply with the translation only."),
                        Triple(t("Zrób z tego e-mail", "Turn into an email"), t("Piszę e-mail…", "Writing an email…"), "Rewrite this note as a short, friendly, well-structured email with a greeting and sign-off.$rules"),
                    ).forEach { (label, busy, prompt) ->
                        DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; ai(busy, prompt) })
                    }
                }
            }
            Box {
                IconButton(onClick = { more = true }) { Text("⋯", fontSize = 22.sp, color = MaterialTheme.colorScheme.onSurface) }
                DropdownMenu(expanded = more, onDismissRequest = { more = false }) {
                    DropdownMenuItem(text = { Text(t("Kopiuj wszystko", "Copy all")) }, onClick = { more = false; clip.setText(AnnotatedString(text)) })
                    DropdownMenuItem(text = { Text(t("Udostępnij", "Share")) }, onClick = {
                        more = false
                        a.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null))
                    })
                    DropdownMenuItem(text = { Text(t("Usuń notatkę", "Delete note")) }, onClick = { more = false; a.data.deleteNote(id); text = ""; close() })
                }
            }
        }
        Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 20.dp)) {
            if (text.isEmpty()) Text(t("Pisz albo stuknij mikrofon i mów…", "Type, or tap the mic and talk…"), fontSize = 18.sp, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f))
            BasicTextField(
                value = text, onValueChange = { save(it) },
                textStyle = TextStyle(fontSize = 18.sp, lineHeight = 26.sp, color = MaterialTheme.colorScheme.onSurface),
                cursorBrush = SolidColor(MaterialTheme.colorScheme.onSurface),
                modifier = Modifier.fillMaxSize(),
            )
        }
        message?.let {
            Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.align(Alignment.CenterHorizontally).padding(bottom = 6.dp))
        }
        Row(
            Modifier.padding(16.dp).fillMaxWidth().height(72.dp).shadow(12.dp, CircleShape).clip(CircleShape)
                .background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            when (state) {
                NoteState.LISTENING -> {
                    RoundButton(R.drawable.ic_close, primary = false) { stop(false) }
                    Row(Modifier.weight(1f).height(40.dp), horizontalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
                        for (i in -(levels.size - 1) until levels.size) {
                            val l = levels[kotlin.math.abs(i)].coerceIn(0f, 1f)
                            Box(Modifier.width(3.dp).height((3 + l * 37).dp).clip(CircleShape).background(MaterialTheme.colorScheme.onSurface))
                        }
                    }
                    RoundButton(R.drawable.ic_check, primary = true) { stop(true) }
                }
                NoteState.WORKING -> {
                    CircularProgressIndicator(Modifier.padding(start = 12.dp).size(24.dp), strokeWidth = 2.dp)
                    Text(working, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(start = 12.dp))
                }
                NoteState.IDLE -> {
                    if (undo != null) TextButton(onClick = { undo?.let { save(it) }; undo = null }) { Text(t("↶ Cofnij AI", "↶ Undo AI")) }
                    Spacer(Modifier.weight(1f))
                    RoundButton(R.drawable.ic_mic, primary = true) { start() }
                }
            }
        }
    }
}

@Composable
private fun RoundButton(icon: Int, primary: Boolean, onClick: () -> Unit) {
    Box(
        Modifier.size(52.dp).clip(CircleShape)
            .background(if (primary) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(painterResource(icon), null, tint = if (primary) MaterialTheme.colorScheme.surface else MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(24.dp))
    }
}

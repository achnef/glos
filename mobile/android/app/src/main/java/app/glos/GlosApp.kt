@file:OptIn(ExperimentalMaterial3Api::class)

package app.glos

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.animateIntAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.ui.draw.shadow
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import kotlinx.coroutines.launch
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private enum class Tab4 { HOME, NOTES, VOICE, SETTINGS }

@Composable
fun GlosApp(a: MainActivity, tick: Int) {
    var tab by remember { mutableStateOf(Tab4.HOME) }
    var editing by remember { mutableStateOf(false) }
    val t = a::t
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        // Tablets and foldables: keep a comfortable reading width, centred.
        Box(
            Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal)),
            contentAlignment = Alignment.TopCenter,
        ) {
            // Room for the floating tab pill. The pill sits above the system navigation bar (gesture line or the
            // three buttons), so the screens clear that too; otherwise buttons at the bottom (the Notes mic, the
            // Words +) end up behind the pill.
            Box(
                Modifier.widthIn(max = 760.dp).fillMaxSize()
                    .then(if (editing) Modifier else Modifier.windowInsetsPadding(WindowInsets.navigationBars.only(WindowInsetsSides.Bottom)))
                    .padding(bottom = if (editing) 0.dp else 84.dp),
            ) {
                when (tab) {
                    Tab4.HOME -> HomeScreen(a, tick)
                    Tab4.NOTES -> NotesScreen(a, tick) { editing = it }
                    Tab4.VOICE -> VoiceScreen(a, tick)
                    Tab4.SETTINGS -> SettingsScreen(a, tick)
                }
            }
        }
        // Floating pill tab bar.
        AnimatedVisibility(!editing, modifier = Modifier.align(Alignment.BottomCenter), enter = fadeIn(), exit = fadeOut()) {
            Row(
                Modifier.windowInsetsPadding(WindowInsets.navigationBars).padding(horizontal = 16.dp, vertical = 8.dp)
                    .widthIn(max = 520.dp).fillMaxWidth()
                    .shadow(16.dp, CircleShape, clip = false)
                    .clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainer)
                    .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape).padding(6.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                listOf(
                    Triple(Tab4.HOME, R.drawable.ic_mic, t("Dyktowanie", "Dictate")),
                    Triple(Tab4.NOTES, R.drawable.ic_note, t("Notatki", "Notes")),
                    Triple(Tab4.VOICE, R.drawable.ic_book, t("Słowa", "Words")),
                    Triple(Tab4.SETTINGS, R.drawable.ic_person, t("Konto", "Account")),
                ).forEach { (id, icon, label) ->
                    val on = tab == id
                    Column(
                        Modifier.weight(1f).clip(CircleShape)
                            .background(if (on) MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f) else Color.Transparent)
                            .clickable { tab = id }.padding(vertical = 8.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Icon(painterResource(icon), null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(22.dp))
                        Text(label, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold, maxLines = 1,
                            color = MaterialTheme.colorScheme.onSurface.copy(alpha = if (on) 1f else 0.7f))
                    }
                }
            }
        }
    }
}

/** Words: dictionary and style in one place. */
@Composable
private fun VoiceScreen(a: MainActivity, tick: Int) {
    var page by remember { mutableIntStateOf(0) }
    Column(Modifier.fillMaxSize()) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp)) {
            listOf(a.t("Słownik", "Dictionary"), a.t("Styl", "Style")).forEachIndexed { i, label ->
                SegmentedButton(selected = page == i, onClick = { page = i }, shape = SegmentedButtonDefaults.itemShape(i, 2)) { Text(label) }
            }
        }
        Box(Modifier.weight(1f)) {
            if (page == 0) WordsScreen(a, tick) else key(tick) { StylesScreen(a) }
        }
    }
}

// ---------------------------------------------------------------- shared pieces

@Composable
private fun Header(title: String, sub: String? = null) {
    Column(Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = MaterialTheme.typography.headlineMedium)
        }
        if (sub != null) Text(sub, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 6.dp))
    }
}

@Composable
internal fun Section(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Card(
        modifier = modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
        shape = RoundedCornerShape(Tokens.Radius.lg),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainer),
    ) { Column(Modifier.padding(20.dp)) { content() } }
}

// ---------------------------------------------------------------- home

@Composable
private fun HomeScreen(a: MainActivity, tick: Int) {
    val t = a::t
    var history by remember { mutableStateOf(a.data.history()) }
    var query by remember { mutableStateOf("") }
    var refresh by remember { mutableIntStateOf(0) }
    LaunchedEffect(tick, refresh) { history = a.data.history() }
    val stats = remember(history) { StatsCalc.compute(history) }
    val bubble = a.bubbleEnabled()
    val kb = a.keyboardActive()
    val mic = a.micAllowed()
    val code = a.account.ready()
    val ready = (bubble || kb) && mic && code
    val shown = history.filter { query.isBlank() || it.text.contains(query, true) || it.app.contains(query, true) }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
        item { Header(t("Głosay", "Glosay"), if (ready) t("Przytrzymaj mikrofon na klawiaturze Głosay albo dymek i mów.", "Hold the mic on the Glosay keyboard, or the bubble, and speak.") else null) }
        item { AnimatedVisibility(!ready) { SetupCard(a, bubble, kb, mic, code) } }
        item { StatsHero(a, stats) }
        item { TryCard(a) }
        item {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 18.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(t("Historia", "History"), style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
                Text("${history.size}", color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        if (history.isNotEmpty()) item {
            OutlinedTextField(
                value = query, onValueChange = { query = it }, singleLine = true,
                leadingIcon = { Icon(Icons.Default.Search, null) },
                placeholder = { Text(t("Szukaj w podyktowanych tekstach", "Search your dictations")) },
                shape = RoundedCornerShape(Tokens.Radius.md),
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            )
        }
        if (history.isEmpty()) item {
            Section {
                Text(t("Tu pojawi się wszystko, co podyktujesz.", "Everything you dictate shows up here."), style = MaterialTheme.typography.titleMedium)
                Text(
                    t("Historia zostaje tylko na tym telefonie. Możesz ją wyłączyć w Ustawieniach.", "History stays on this phone only. You can turn it off in Settings."),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp),
                )
            }
        }
        var lastDay = ""
        shown.forEach { h ->
            val day = dayLabel(a, h.ts)
            if (day != lastDay) {
                lastDay = day
                item(key = "d$day") { Text(day, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(start = 22.dp, top = 12.dp, bottom = 2.dp)) }
            }
            item(key = h.ts) { HistoryRow(a, h) { a.data.deleteHistory(h.ts); refresh++ } }
        }
    }
}

private fun dayLabel(a: MainActivity, ts: Long): String {
    val d = StatsCalc.dayStart(ts)
    val today = StatsCalc.dayStart(System.currentTimeMillis())
    return when ((today - d) / 86_400_000L) {
        0L -> a.t("Dziś", "Today")
        1L -> a.t("Wczoraj", "Yesterday")
        else -> SimpleDateFormat("EEEE, d MMMM", Locale.getDefault()).format(Date(ts)).replaceFirstChar { it.uppercase() }
    }
}

@Composable
private fun SetupCard(a: MainActivity, bubble: Boolean, kb: Boolean, mic: Boolean, code: Boolean) {
    val t = a::t
    val way = bubble || kb
    // Switched on in Settings but another keyboard (e.g. Samsung) is still the one in use.
    val kbEnabled = a.keyboardEnabled()
    val done = listOf(way, mic, code).count { it }
    val progress by animateFloatAsState(done / 3f, tween(600), label = "setup")
    var disclosure by remember { mutableStateOf(false) }
    var login by remember { mutableStateOf(false) }
    Section {
        Text(t("Jeszcze $done z 3 kroków", "$done of 3 steps done"), style = MaterialTheme.typography.titleMedium)
        LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp).height(6.dp).clip(CircleShape))
        // Step 1: either way works; both can be on. The bubble needs Accessibility, which Android 13+
        // marks as a restricted setting for apps installed outside Google Play.
        SetupStep(1, t("Wybierz, jak dyktować", "Choose how to dictate"),
            t("Dymek, klawiatura Głosay albo oba. Zmienisz to w Ustawieniach.", "The bubble, the Glosay keyboard, or both. You can change this in Settings."), way, null) {}
        if (!way) {
            SetupOption(
                t("Pływający dymek", "Floating bubble"),
                t("Nad Twoją klawiaturą (np. Samsung). Dotknij i mów.", "Over your own keyboard (e.g. Samsung). Tap and speak."),
                t("Włącz", "Turn on"),
            ) { disclosure = true }
            SetupOption(
                t("Klawiatura Głosay", "Glosay keyboard"),
                if (kbEnabled) t("Jest włączona, ale piszesz inną klawiaturą. Wybierz Głosay.", "It's on, but another keyboard is in use. Pick Glosay.")
                else t("Zamiast Twojej klawiatury, z mikrofonem.", "Replaces your keyboard, with a mic key."),
                if (kbEnabled) t("Wybierz", "Choose") else t("Włącz", "Turn on"),
            ) { if (kbEnabled) a.pickKeyboard() else a.openKeyboardSettings() }
        }
        SetupStep(2, t("Zezwól na mikrofon", "Allow the microphone"), t("Głosay słucha tylko, gdy trzymasz mikrofon.", "Glosay only listens while you hold the mic."), mic, t("Zezwól", "Allow")) { a.askMic() }
        SetupStep(3, t("Zaloguj się", "Sign in"), t("Jedno konto na telefonie i komputerze.", "One account on your phone and computer."), code, t("Zaloguj", "Sign in")) { login = true }
    }
    if (login) LoginDialog(a) { login = false }
    if (disclosure) AlertDialog(
        onDismissRequest = { disclosure = false },
        title = { Text(a.getString(R.string.disclosure_title)) },
        text = {
            Column {
                Text(a.getString(R.string.disclosure_text))
                Text(
                    t("Jeśli przełącznik Głosay jest szary („Ustawienie ograniczone”): Ustawienia → Aplikacje → Głosay → ⋮ → Zezwól na ograniczone ustawienia.",
                      "If the Glosay switch is grey (\"Restricted setting\"): Settings → Apps → Glosay → ⋮ → Allow restricted settings."),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 10.dp),
                )
                TextButton(onClick = { disclosure = false; a.openAppSettings() }) { Text(t("Ustawienia aplikacji", "App settings")) }
            }
        },
        confirmButton = { Button(onClick = { disclosure = false; a.openAccessibility() }) { Text(a.getString(R.string.disclosure_ok)) } },
        dismissButton = { TextButton(onClick = { disclosure = false }) { Text(a.getString(R.string.disclosure_cancel)) } },
    )
}

/** One way to dictate inside step 1, indented under it. */
@Composable
private fun SetupOption(title: String, sub: String, action: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(start = 42.dp, top = 2.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 12.dp)) {
            Text(title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            Text(sub, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        OutlinedButton(onClick = onClick, contentPadding = PaddingValues(horizontal = 14.dp)) { Text(action) }
    }
}

@Composable
private fun SetupStep(n: Int, title: String, sub: String, done: Boolean, action: String?, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier.size(30.dp).clip(CircleShape).background(if (done) Glos.Ok else MaterialTheme.colorScheme.onSurface),
            contentAlignment = Alignment.Center,
        ) {
            if (done) Icon(Icons.Default.Check, null, tint = Color.White, modifier = Modifier.size(18.dp))
            else Text("$n", color = MaterialTheme.colorScheme.surface, fontWeight = FontWeight.Bold)
        }
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall)
            Text(sub, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (!done && action != null) Button(onClick = onClick, contentPadding = PaddingValues(horizontal = 16.dp)) { Text(action) }
    }
}

@Composable
private fun StatsHero(a: MainActivity, s: Stats) {
    val t = a::t
    val words by animateIntAsState(s.weekWords, tween(900), label = "w")
    val max = (s.days.maxOrNull() ?: 0).coerceAtLeast(1)
    val dayNames = remember {
        val f = SimpleDateFormat("EEEEE", Locale.getDefault())
        (6 downTo 0).map { ago -> f.format(Date(System.currentTimeMillis() - ago * 86_400_000L)).uppercase() }
    }
    Box(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp).clip(RoundedCornerShape(Tokens.Radius.lg))
            .background(MaterialTheme.colorScheme.surfaceContainer),
    ) {
        Column(Modifier.padding(22.dp)) {
            Text(
                t("Twój tydzień", "Your week"),
                style = MaterialTheme.typography.headlineMedium, modifier = Modifier.padding(bottom = 10.dp),
            )
            Text(t("W tym tygodniu", "This week"), color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.8f), style = MaterialTheme.typography.labelLarge)
            Row(verticalAlignment = Alignment.Bottom) {
                Text("%,d".format(words).replace(',', ' '), color = MaterialTheme.colorScheme.onSurface, fontSize = 46.sp, fontWeight = FontWeight.Bold, letterSpacing = (-1.5).sp)
                Text(" " + t("słów", "words"), color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.85f), fontSize = 18.sp, modifier = Modifier.padding(bottom = 9.dp))
            }
            // weekly bars
            Row(Modifier.fillMaxWidth().height(86.dp).padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
                s.days.forEachIndexed { i, v ->
                    val h by animateFloatAsState(if (v == 0) 0.06f else v / max.toFloat(), tween(700, delayMillis = i * 60), label = "bar$i")
                    Column(Modifier.weight(1f).fillMaxHeight(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Bottom) {
                        Box(Modifier.fillMaxWidth().fillMaxHeight(h * 0.78f).clip(RoundedCornerShape(Tokens.Radius.sm)).background(if (i == 6) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.18f)))
                        Text(dayNames[i], color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.75f), fontSize = 11.sp, modifier = Modifier.padding(top = 4.dp))
                    }
                }
            }
            Row(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                MiniStat(Modifier.weight(1f), "${s.savedMinutes} min", t("zaoszczędzone", "saved"))
                MiniStat(Modifier.weight(1f), if (s.wpm > 0) "${s.wpm}" else "–", t("słów/min", "words/min"))
                MiniStat(Modifier.weight(1f), "${s.streak}", t("dni z rzędu", "day streak"))
            }
        }
    }
}

@Composable
private fun MiniStat(m: Modifier, value: String, label: String) {
    Column(m.clip(RoundedCornerShape(Tokens.Radius.md)).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.06f)).padding(horizontal = 12.dp, vertical = 10.dp)) {
        Text(value, color = MaterialTheme.colorScheme.onSurface, fontWeight = FontWeight.Bold, fontSize = 18.sp)
        Text(label, color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.8f), fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun TryCard(a: MainActivity) {
    var text by remember { mutableStateOf("") }
    Section {
        Text(a.t("Wypróbuj", "Try it"), style = MaterialTheme.typography.titleMedium)
        OutlinedTextField(
            value = text, onValueChange = { text = it }, minLines = 3, shape = RoundedCornerShape(Tokens.Radius.md),
            placeholder = { Text(a.getString(R.string.try_hint)) },
            modifier = Modifier.fillMaxWidth().padding(top = 10.dp),
        )
    }
}

@Composable
private fun HistoryRow(a: MainActivity, h: HistoryItem, onDelete: () -> Unit) {
    val clip = LocalClipboardManager.current
    var open by remember { mutableStateOf(false) }
    var copied by remember { mutableStateOf(false) }
    Card(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).animateContentSize().clickable { open = !open },
        shape = RoundedCornerShape(Tokens.Radius.lg),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainer),
    ) {
        Column(Modifier.padding(horizontal = 20.dp, vertical = 16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(h.ts)), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (h.app.isNotBlank()) {
                    Spacer(Modifier.width(8.dp))
                    Text(h.app, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onPrimaryContainer,
                        modifier = Modifier.clip(CircleShape).background(MaterialTheme.colorScheme.primaryContainer).padding(horizontal = 8.dp, vertical = 2.dp))
                }
                Spacer(Modifier.weight(1f))
                Text("${h.words} " + a.t("sł.", "w"), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text(h.text, style = MaterialTheme.typography.bodyLarge, maxLines = if (open) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
            AnimatedVisibility(open, enter = expandVertically() + fadeIn(), exit = shrinkVertically() + fadeOut()) {
                Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { clip.setText(AnnotatedString(h.text)); copied = true }) {
                        Text(if (copied) a.t("Skopiowano", "Copied") else a.t("Kopiuj", "Copy"))
                    }
                    // Shows "Added" once this text is in Notes, and never saves it twice.
                    var added by remember(h.text) { mutableStateOf(a.data.notes().any { it.text == h.text }) }
                    OutlinedButton(enabled = !added, onClick = {
                        a.data.saveNote(java.util.UUID.randomUUID().toString(), h.text); a.syncInBackground(); added = true
                    }) {
                        if (added) { Icon(Icons.Default.Check, null, Modifier.size(16.dp)); Spacer(Modifier.width(4.dp)) }
                        Text(if (added) a.t("Dodano", "Added") else a.t("Do notatki", "To note"))
                    }
                    TextButton(onClick = onDelete) { Icon(Icons.Default.Delete, null); Spacer(Modifier.width(4.dp)); Text(a.t("Usuń", "Delete")) }
                }
            }
        }
    }
}

// ---------------------------------------------------------------- dictionary, replacements, snippets

@Composable
private fun WordsScreen(a: MainActivity, tick: Int) {
    val t = a::t
    var tab by remember { mutableIntStateOf(0) }
    var words by remember { mutableStateOf(a.data.words()) }
    var reps by remember { mutableStateOf(a.data.replacements()) }
    var snips by remember { mutableStateOf(a.data.snippets()) }
    var adding by remember { mutableStateOf(false) }
    LaunchedEffect(tick) { words = a.data.words(); reps = a.data.replacements(); snips = a.data.snippets() }

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize()) {
            Header(t("Słownik", "Dictionary"), t("Imiona, nazwy i terminy, które Głosay ma pisać poprawnie, oraz zamiany i gotowe fragmenty tekstu.", "Names and terms Glosay should spell right, plus replacements and ready-made text snippets."))
            TabRow(selectedTabIndex = tab, containerColor = Color.Transparent, modifier = Modifier.padding(horizontal = 8.dp)) {
                listOf(t("Słowa", "Words"), t("Zamiany", "Replace"), t("Fragmenty", "Snippets")).forEachIndexed { i, s ->
                    Tab(selected = tab == i, onClick = { tab = i }, text = { Text(s) })
                }
            }
            val hint = when (tab) {
                0 -> t("Imiona, nazwy firm i terminy. Głosay zapisze je poprawnie i odmieni: Kowalczyk → Kowalczyka.", "Names, brands and terms. Glosay spells them right, in every form.")
                1 -> t("Gdy Głosay usłyszy pierwsze, wpisze drugie. Np. „glosay” → „Głosay”.", "When Glosay hears the first, it writes the second.")
                else -> t("Powiedz krótką frazę, a Głosay wstawi cały tekst. Np. „mój adres”.", "Say a short phrase and Glosay inserts the full text.")
            }
            Text(hint, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(20.dp, 14.dp, 20.dp, 6.dp))
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 96.dp)) {
                when (tab) {
                    0 -> items(words, key = { "w" + it.word }) { w ->
                        EntryRow(w.word, null) { words = words - w; a.data.setWords(words); a.background { a.account.deleteRemote("word", w.word) } }
                    }
                    1 -> items(reps, key = { "r" + it.from }) { r ->
                        EntryRow(r.from, r.to) { reps = reps - r; a.data.setReplacements(reps); a.background { a.account.deleteRemote("replace", r.from) } }
                    }
                    else -> items(snips, key = { "s" + it.trigger }) { s ->
                        EntryRow(s.trigger, s.text) { snips = snips - s; a.data.setSnippets(snips); a.background { a.account.deleteRemote("snippet", s.trigger) } }
                    }
                }
                val empty = when (tab) { 0 -> words.isEmpty(); 1 -> reps.isEmpty(); else -> snips.isEmpty() }
                if (empty) item {
                    Text(t("Nic tu jeszcze nie ma. Dodaj pierwszą pozycję przyciskiem +.", "Nothing here yet. Add your first entry with +."),
                        color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(20.dp))
                }
            }
        }
        FloatingActionButton(
            onClick = { adding = true }, containerColor = MaterialTheme.colorScheme.primary, contentColor = MaterialTheme.colorScheme.onPrimary,
            modifier = Modifier.align(Alignment.BottomEnd).padding(20.dp),
        ) { Icon(Icons.Default.Add, t("Dodaj", "Add")) }
    }

    if (adding) {
        var first by remember { mutableStateOf("") }
        var second by remember { mutableStateOf("") }
        val needsSecond = tab != 0
        AlertDialog(
            onDismissRequest = { adding = false },
            title = { Text(when (tab) { 0 -> t("Nowe słowo", "New word"); 1 -> t("Nowa zamiana", "New replacement"); else -> t("Nowy fragment", "New snippet") }) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedTextField(first, { first = it }, singleLine = true, label = {
                        Text(when (tab) { 0 -> t("Słowo lub nazwa", "Word or name"); 1 -> t("Gdy usłyszysz", "When you hear"); else -> t("Gdy powiem", "When I say") })
                    })
                    if (needsSecond) OutlinedTextField(second, { second = it }, minLines = if (tab == 2) 3 else 1, label = {
                        Text(if (tab == 1) t("Napisz", "Write") else t("Wstaw tekst", "Insert text"))
                    })
                }
            },
            confirmButton = {
                Button(enabled = first.isNotBlank() && (!needsSecond || second.isNotBlank()), onClick = {
                    when (tab) {
                        0 -> { words = (words + DictWord(first.trim())).distinctBy { it.word.lowercase() }; a.data.setWords(words) }
                        1 -> { reps = (reps + Replacement(first.trim(), second.trim())).distinctBy { it.from.lowercase() }; a.data.setReplacements(reps) }
                        else -> { snips = (snips + Snippet(first.trim(), second.trim())).distinctBy { it.trigger.lowercase() }; a.data.setSnippets(snips) }
                    }
                    adding = false
                    a.background { a.account.sync(a.data) }
                }) { Text(t("Dodaj", "Add")) }
            },
            dismissButton = { TextButton(onClick = { adding = false }) { Text(t("Anuluj", "Cancel")) } },
        )
    }
}

@Composable
private fun EntryRow(first: String, second: String?, onDelete: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).clip(RoundedCornerShape(Tokens.Radius.md))
            .background(MaterialTheme.colorScheme.surfaceContainer).padding(start = 16.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(first, style = MaterialTheme.typography.titleMedium)
            if (second != null) Text("→ $second", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        IconButton(onClick = onDelete) { Icon(Icons.Default.Delete, null, tint = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}

// ---------------------------------------------------------------- styles

@Composable
private fun StylesScreen(a: MainActivity) {
    val t = a::t
    var on by remember { mutableStateOf(a.prefs.rewrite) }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
        item { Header(t("Style", "Styles"), t("Głosay pisze inaczej w czacie, inaczej w mailu. Wybierz ton dla każdego rodzaju aplikacji.", "Glosay writes differently in chat and in email. Pick a tone for each kind of app.")) }
        item {
            Section {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(t("Dopasuj styl do aplikacji", "Match the style of the app"), style = MaterialTheme.typography.titleMedium)
                        Text(t("Wyłączone: tylko interpunkcja i usuwanie „yyy”.", "Off: punctuation and filler removal only."), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Switch(checked = on, onCheckedChange = { on = it; a.prefs.rewrite = it; a.background { a.account.pushSettings() } })
                }
            }
        }
        if (on) {
            item { ToneCard(a, "chat", t("Komunikatory", "Messages"), "WhatsApp, Messenger, Slack, SMS") }
            item { ToneCard(a, "email", t("E-mail", "Email"), "Gmail, Outlook") }
            item { ToneCard(a, "other", t("Inne aplikacje", "Other apps"), t("Notatki, dokumenty, przeglądarka", "Notes, documents, browser")) }
        }
    }
}

@Composable
private fun ToneCard(a: MainActivity, key: String, title: String, apps: String) {
    val t = a::t
    var tone by remember { mutableStateOf(a.prefs.tone(key)) }
    val sample = when (tone) {
        "formal" -> if (key == "email") t("Dzień dobry,\nprzesyłam fakturę za grudzień. Termin płatności: 14 dni.\nPozdrawiam", "Hello Anna,\nplease find the December invoice attached. Payment is due in 14 days.\nBest regards")
            else t("Będę za piętnaście minut. Proszę zacząć beze mnie.", "I will be there in fifteen minutes. Please start without me.")
        "very_casual" -> t("będę za 15 min, zaczynajcie bez mnie", "be there in 15, start without me")
        else -> if (key == "email") t("Cześć Aniu,\nwysyłam fakturę za grudzień. Termin: 14 dni.\nDzięki!", "Hi Anna,\nhere's the December invoice. Due in 14 days.\nThanks!")
            else t("Będę za 15 minut, zaczynajcie beze mnie", "I'll be there in 15 minutes, start without me")
    }
    Section(Modifier.animateContentSize()) {
        Text(title, style = MaterialTheme.typography.titleMedium)
        Text(apps, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("formal" to t("Formalnie", "Formal"), "casual" to t("Swobodnie", "Casual"), "very_casual" to t("Luźno", "Very casual")).forEach { (id, label) ->
                FilterChip(selected = tone == id, onClick = { tone = id; a.prefs.setTone(key, id); a.background { a.account.pushSettings() } }, label = { Text(label) })
            }
        }
        Box(Modifier.fillMaxWidth().padding(top = 12.dp).clip(RoundedCornerShape(Tokens.Radius.md)).background(MaterialTheme.colorScheme.primaryContainer).padding(14.dp)) {
            Text(sample, color = MaterialTheme.colorScheme.onPrimaryContainer, style = MaterialTheme.typography.bodyLarge)
        }
    }
}

// ---------------------------------------------------------------- settings

@Composable
private fun SettingsScreen(a: MainActivity, tick: Int) {
    val t = a::t
    var code by remember { mutableStateOf(a.prefs.accessCode) }
    var server by remember { mutableStateOf(a.prefs.serverUrl) }
    var check by remember { mutableStateOf("") }
    var lang by remember(tick) { mutableStateOf(a.prefs.language) }
    var spoken by remember(tick) { mutableStateOf(a.prefs.spokenLanguages) }
    var size by remember { mutableIntStateOf(a.prefs.bubbleSize) }
    var haptics by remember { mutableStateOf(a.prefs.haptics) }
    var bubbleOn by remember { mutableStateOf(a.prefs.bubbleEnabled) }
    var saveHistory by remember { mutableStateOf(a.prefs.saveHistory) }
    var speechHints by remember { mutableStateOf(a.prefs.speechHints) }
    var showServer by remember { mutableStateOf(false) }
    var confirmClear by remember { mutableStateOf(false) }
    val bubbleAllowed = remember(tick) { a.bubbleEnabled() }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
        item { Header(t("Ustawienia", "Settings")) }
        item { AccountSection(a, tick) }
        if (a.account.signedIn) item { PlanSection(a, tick) }
        item {
            Section {
                TextButton(onClick = { showServer = !showServer }, contentPadding = PaddingValues(0.dp)) { Text(t("Kod bety i serwer", "Beta code and server")) }
                AnimatedVisibility(showServer) {
                    Column {
                        OutlinedTextField(code, { code = it.trim(); a.prefs.accessCode = code; a.refresh() }, singleLine = true, shape = RoundedCornerShape(Tokens.Radius.md),
                            label = { Text(t("Kod dostępu (opcjonalnie)", "Access code (optional)")) }, modifier = Modifier.fillMaxWidth())
                        OutlinedTextField(server, { server = it; a.prefs.serverUrl = it }, singleLine = true, shape = RoundedCornerShape(Tokens.Radius.md),
                            label = { Text(t("Serwer", "Server")) }, modifier = Modifier.fillMaxWidth().padding(top = 8.dp))
                        Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                            Button(onClick = {
                                check = t("Sprawdzam…", "Checking…")
                                Thread {
                                    val msg = try {
                                        t("Działa · ", "Works · ") + CloudClient(a.prefs.serverUrl, a.account.bearer()).check()
                                    } catch (e: CloudError) {
                                        when (e.kind) {
                                            CloudError.Kind.NO_CODE -> t("Zaloguj się albo wpisz kod", "Sign in or enter a code")
                                            CloudError.Kind.BAD_CODE -> t("Nie działa: zaloguj się ponownie", "Not accepted: sign in again")
                                            CloudError.Kind.BLOCKED -> CloudError.blockedText(a, e)
                                            CloudError.Kind.NETWORK -> t("Brak połączenia", "No connection")
                                            else -> t("Serwer nie odpowiedział", "The server didn't respond")
                                        }
                                    } catch (e: Exception) { t("Serwer nie odpowiedział", "The server didn't respond") }
                                    a.runOnUiThread { check = msg }
                                }.start()
                            }) { Text(t("Sprawdź połączenie", "Test connection")) }
                            Text(check, modifier = Modifier.padding(start = 12.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        }
        item {
            Section {
                Text(t("Języki, którymi mówisz", "Languages you speak"), style = MaterialTheme.typography.titleMedium)
                val ui = UIText.language(a)
                Languages.AVAILABLE.forEach { code ->
                    ToggleRow(Languages.name(code, ui), code in spoken) { on ->
                        val next = Languages.AVAILABLE.filter { (it in spoken && it != code) || (on && it == code) }
                        if (next.isNotEmpty()) {
                            spoken = next; a.prefs.spokenLanguages = next
                            if (lang != "auto" && lang !in next) { lang = "auto"; a.prefs.language = "auto" }
                            a.background { a.account.pushSettings() }
                        }
                    }
                }
                Text(t("Rozpoznawanie", "Recognition"), style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = 14.dp))
                val opts = listOf("auto" to t("Auto", "Auto")) + spoken.map { it to it.uppercase() }
                // With many languages the row scrolls sideways instead of squeezing the buttons.
                SingleChoiceSegmentedButtonRow(
                    (if (opts.size > 4) Modifier.horizontalScroll(rememberScrollState()) else Modifier.fillMaxWidth()).padding(top = 8.dp)
                ) {
                    opts.forEachIndexed { i, (id, label) ->
                        SegmentedButton(selected = lang == id, onClick = { lang = id; a.prefs.language = id; a.background { a.account.pushSettings() } }, shape = SegmentedButtonDefaults.itemShape(i, opts.size)) { Text(label) }
                    }
                }
                Text(t("Głosay sam rozpoznaje, w którym języku mówisz, i uczy się, którego używasz najczęściej. Nie musisz niczego przełączać.",
                       "Glosay detects which language you speak and learns which one you use most. You don't need to switch anything."),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 8.dp))
            }
        }
        item {
            Section {
                Text(t("Dymek", "Bubble"), style = MaterialTheme.typography.titleMedium)
                ToggleRow(t("Pokazuj dymek nad klawiaturą", "Show the bubble above the keyboard"), bubbleOn) { bubbleOn = it; a.prefs.bubbleEnabled = it }
                ToggleRow(t("Wibracje", "Haptics"), haptics) { haptics = it; a.prefs.haptics = it }
                Text(t("Rozmiar", "Size"), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 8.dp))
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(top = 8.dp)) {
                    val opts = listOf(40 to t("Mały", "Small"), 48 to t("Średni", "Medium"), 56 to t("Duży", "Large"))
                    opts.forEachIndexed { i, (v, label) ->
                        SegmentedButton(selected = size == v, onClick = { size = v; a.prefs.bubbleSize = v }, shape = SegmentedButtonDefaults.itemShape(i, opts.size)) { Text(label) }
                    }
                }
                Text(t("Przeciągnij dymek palcem, aby go przesunąć. Zapamiętamy miejsce.", "Drag the bubble with your finger to move it. Glosay remembers the spot."),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 10.dp))
                if (!bubbleAllowed) OutlinedButton(onClick = { a.openAccessibility() }, modifier = Modifier.padding(top = 10.dp)) {
                    Text(t("Włącz dymek w Ułatwieniach dostępu", "Turn on the bubble in Accessibility"))
                }
            }
        }
        // The Glosay keyboard: the other way to dictate. Both can be on at the same time.
        item {
            val kbOn = remember(tick) { a.keyboardEnabled() }
            val kbUsed = remember(tick) { a.keyboardActive() }
            Section {
                Text(t("Klawiatura Głosay", "Glosay keyboard"), style = MaterialTheme.typography.titleMedium)
                Text(
                    when {
                        kbUsed -> t("W użyciu. Mikrofon jest na klawiaturze.", "In use. The mic is on the keyboard.")
                        kbOn -> t("Włączona, ale teraz piszesz inną klawiaturą.", "Switched on, but another keyboard is in use now.")
                        else -> t("Wyłączona. Możesz używać tylko dymka albo obu naraz.", "Off. You can use just the bubble, or both.")
                    },
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp),
                )
                Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (kbOn) OutlinedButton(onClick = { a.pickKeyboard() }) { Text(t("Zmień klawiaturę", "Switch keyboard")) }
                    OutlinedButton(onClick = { a.openKeyboardSettings() }) { Text(if (kbOn) t("Ustawienia klawiatur", "Keyboard settings") else t("Włącz klawiaturę Głosay", "Turn on the Glosay keyboard")) }
                }
            }
        }
        item {
            Section {
                ToggleRow(t("Podpowiadaj słownik rozpoznawaniu mowy", "Use the dictionary as speech hints"), speechHints) { speechHints = it; a.prefs.speechHints = it }
                Text(t("Włączone: rozpoznawanie mowy dostaje Twoje słowa ze słownika jako podpowiedzi. Jeśli Głosay często źle słyszy zwykłe słowa, wyłącz i porównaj. Słownik i tak poprawia pisownię przy porządkowaniu tekstu.",
                       "On: speech recognition gets your dictionary words as hints. If Glosay often mishears ordinary words, turn this off and compare. The dictionary still fixes spelling during clean-up."),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 6.dp))
            }
        }
        item {
            Section {
                Text(t("Prywatność", "Privacy"), style = MaterialTheme.typography.titleMedium)
                ToggleRow(t("Zapisuj historię na telefonie", "Keep history on this phone"), saveHistory) { saveHistory = it; a.prefs.saveHistory = it }
                OutlinedButton(onClick = { confirmClear = true }, modifier = Modifier.padding(top = 6.dp)) { Text(t("Wyczyść historię", "Clear history")) }
                Text(a.getString(R.string.privacy_note), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 10.dp))
            }
        }
        item {
            Section {
                Text(t("Wolisz klawiaturę?", "Prefer a keyboard?"), style = MaterialTheme.typography.titleMedium)
                Text(t("Zamiast dymka możesz używać klawiatury Głosay.", "You can use the Glosay keyboard instead of the bubble."), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { a.openKeyboardSettings() }) { Text(t("Włącz", "Turn on")) }
                    OutlinedButton(onClick = { a.pickKeyboard() }) { Text(t("Wybierz", "Choose")) }
                }
            }
        }
        item {
            val v = try { a.packageManager.getPackageInfo(a.packageName, 0).versionName } catch (_: Exception) { "" }
            Text(t("Głosay", "Glosay") + " $v", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(20.dp))
        }
    }
    if (confirmClear) AlertDialog(
        onDismissRequest = { confirmClear = false },
        title = { Text(t("Wyczyścić historię?", "Clear history?")) },
        text = { Text(t("Usuniemy wszystkie zapisane dyktowania z tego telefonu. Tego nie da się cofnąć.", "All saved dictations will be removed from this phone. This can't be undone.")) },
        confirmButton = { Button(onClick = { a.data.clearHistory(); confirmClear = false; a.refresh() }, colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error)) { Text(t("Wyczyść", "Clear")) } },
        dismissButton = { TextButton(onClick = { confirmClear = false }) { Text(t("Anuluj", "Cancel")) } },
    )
}

@Composable
private fun ToggleRow(label: String, value: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, modifier = Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
        Switch(checked = value, onCheckedChange = onChange)
    }
}



// ---------------------------------------------------------------- account

@Composable
private fun AccountSection(a: MainActivity, tick: Int) {
    val t = a::t
    var login by remember { mutableStateOf(false) }
    var syncing by remember { mutableStateOf(false) }
    val signedIn = remember(tick) { a.account.signedIn }
    var details by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var name by remember(tick) { mutableStateOf(a.account.name) }
    var admin by remember(tick) { mutableStateOf(a.account.isAdmin) }
    LaunchedEffect(tick) {
        if (signedIn) Thread { a.account.planInfo(); runCatching { a.account.profile() }; val v = a.account.isAdmin; val n = a.account.name; a.main.post { admin = v; name = n } }.start()
    }
    Section {
        Text(t("Konto", "Account"), style = MaterialTheme.typography.titleMedium)
        if (signedIn) {
            Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(42.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primaryContainer), contentAlignment = Alignment.Center) {
                    Text(name.ifEmpty { a.account.email }.take(1).uppercase(), color = MaterialTheme.colorScheme.onPrimaryContainer, fontWeight = FontWeight.Bold)
                }
                Column(Modifier.padding(horizontal = 12.dp).weight(1f)) {
                    Text(name.ifEmpty { a.account.email }, style = MaterialTheme.typography.titleSmall)
                    Text(if (syncing) t("Synchronizuję…", "Syncing…") else t("Słownik i style synchronizują się z innymi urządzeniami.", "Dictionary and styles sync with your other devices."),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                // Everything about the account in one place. "Admin mode" shows only for owners and admins.
                Box {
                    IconButton(onClick = { menu = true }) { Icon(Icons.Default.Menu, contentDescription = t("Menu", "Menu")) }
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        @Composable
                        fun entry(label: String, color: Color = MaterialTheme.colorScheme.onSurface, enabled: Boolean = true, action: () -> Unit) =
                            DropdownMenuItem(text = { Text(label, color = if (enabled) color else color.copy(alpha = 0.4f)) }, enabled = enabled, onClick = { menu = false; action() })
                        fun page(part: String = "", page: String = "account.html") = a.startActivity(Account.pageIntent(a.prefs, part, page))
                        entry(t("Twoje dane", "Your details")) { details = true }
                        entry(t("Synchronizuj", "Sync now"), enabled = !syncing) { syncing = true; a.background { try { a.account.sync(a.data) } finally { a.main.post { syncing = false } } } }
                        HorizontalDivider()
                        entry(t("Kontakt", "Contact us")) { page("#contact") }
                        entry(t("Pobierz moje dane", "Download my data")) { page("#account") }
                        entry(t("Konto w przeglądarce", "Manage online")) { page() }
                        if (admin) {
                            HorizontalDivider()
                            entry(t("Tryb administratora", "Admin mode")) { page(page = "admin.html") }
                        }
                        HorizontalDivider()
                        entry(t("Wyloguj", "Sign out")) { a.background { a.account.signOut() } }
                        entry(t("Usuń konto", "Delete account"), MaterialTheme.colorScheme.error) { page("#delete") }
                    }
                }
            }
        } else {
            Text(t("Zaloguj się, aby słownik i style były na wszystkich Twoich urządzeniach.", "Sign in to keep your dictionary and styles on all your devices."),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp))
            Button(onClick = { login = true }, modifier = Modifier.padding(top = 12.dp).fillMaxWidth()) { Text(t("Zaloguj się lub utwórz konto", "Sign in or create an account")) }
        }
    }
    if (login) LoginDialog(a) { login = false }
    if (details) DetailsDialog(a) { details = false; name = a.account.name }
}

/** First name, last name and date of birth. All optional, saved to the account. */
@Composable
private fun DetailsDialog(a: MainActivity, onClose: () -> Unit) {
    val t = a::t
    var first by remember { mutableStateOf("") }
    var last by remember { mutableStateOf("") }
    var birthday by remember { mutableStateOf("") }
    var loaded by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf("") }
    val failed = t("Coś poszło nie tak. Spróbuj ponownie.", "Something went wrong. Try again.")

    LaunchedEffect(Unit) {
        Thread {
            val p = runCatching { a.account.profile() }.getOrNull()
            a.main.post {
                // Until the details are here, saving would overwrite them with empty fields.
                if (p == null) msg = failed else { first = p.firstName; last = p.lastName; birthday = p.birthday; loaded = true }
            }
        }.start()
    }

    fun save() {
        busy = true; msg = ""
        Thread {
            val e = runCatching { a.account.saveProfile(Profile(first, last, birthday)) }.exceptionOrNull()
            a.main.post {
                busy = false
                if (e == null) onClose()
                else msg = when ((e as? Profile.Refused)?.message) {
                    "bad birthday" -> t("Sprawdź datę urodzenia.", "Check the date of birth.")
                    "too young" -> t("Głosay jest dla osób od 16 lat.", "Glosay is for people aged 16 and over.")
                    else -> failed
                }
            }
        }.start()
    }

    fun pickDate() {
        val d = runCatching { java.time.LocalDate.parse(birthday) }.getOrDefault(java.time.LocalDate.now().minusYears(30))
        android.app.DatePickerDialog(a, { _, y, m, day -> birthday = java.time.LocalDate.of(y, m + 1, day).toString() }, d.year, d.monthValue - 1, d.dayOfMonth)
            .apply { datePicker.maxDate = System.currentTimeMillis() }.show()
    }

    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(t("Twoje dane", "Your details")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(t("Wszystko opcjonalne.", "All optional."), style = MaterialTheme.typography.bodySmall)
                OutlinedTextField(first, { first = it.take(80) }, label = { Text(t("Imię", "First name")) }, singleLine = true, enabled = loaded && !busy, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(last, { last = it.take(80) }, label = { Text(t("Nazwisko", "Last name")) }, singleLine = true, enabled = loaded && !busy, modifier = Modifier.fillMaxWidth())
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { pickDate() }, enabled = loaded && !busy) {
                        val shown = runCatching { java.time.LocalDate.parse(birthday).format(java.time.format.DateTimeFormatter.ofLocalizedDate(java.time.format.FormatStyle.MEDIUM)) }.getOrNull()
                        Text(t("Data urodzenia", "Date of birth") + if (shown != null) ": $shown" else "")
                    }
                    if (birthday.isNotEmpty()) TextButton(onClick = { birthday = "" }, enabled = !busy) { Text(t("Wyczyść", "Clear")) }
                }
                if (msg.isNotEmpty()) Text(msg, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            }
        },
        confirmButton = { TextButton(onClick = { save() }, enabled = loaded && !busy) { Text(t("Zapisz", "Save")) } },
        dismissButton = { TextButton(onClick = onClose) { Text(t("Anuluj", "Cancel")) } },
    )
}

@Composable
fun LoginDialog(a: MainActivity, onClose: () -> Unit) {
    val t = a::t
    var mode by remember { mutableIntStateOf(0) } // 0 password, 1 email link
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var codeSent by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf("") }
    var ok by remember { mutableStateOf(false) }

    fun message(e: Exception): String = when ((e as? AuthError)?.kind) {
        AuthError.Kind.WRONG_LOGIN -> t("Nieprawidłowy e-mail lub hasło.", "Wrong email or password.")
        AuthError.Kind.EXISTS -> t("Konto z tym e-mailem już istnieje. Zaloguj się.", "An account with this email exists. Sign in instead.")
        AuthError.Kind.CONFIRM_EMAIL -> t("Sprawdź e-mail i kliknij link, aby potwierdzić konto. Potem zaloguj się.", "Check your email and tap the link to confirm, then sign in.")
        AuthError.Kind.BAD_CODE -> t("Jeszcze nie. Kliknij link w e-mailu (na dowolnym urządzeniu).", "Not yet. Tap the link in the email (on any device).")
        AuthError.Kind.NOT_CONFIGURED -> t("Konta nie są jeszcze włączone.", "Accounts aren't switched on yet.")
        AuthError.Kind.NETWORK -> t("Brak połączenia.", "No connection.")
        else -> t("Coś poszło nie tak. Spróbuj ponownie.", "Something went wrong. Try again.")
    }

    fun run(work: () -> Unit, success: String? = null, close: Boolean = true) {
        busy = true; msg = ""
        Thread {
            try {
                work()
                if (close) a.account.sync(a.data)
                a.main.post { busy = false; ok = true; if (success != null) msg = success; if (close) { a.refresh(); onClose() } }
            } catch (e: Exception) {
                a.main.post { busy = false; ok = e is AuthError && e.kind == AuthError.Kind.CONFIRM_EMAIL; msg = message(e) }
            }
        }.start()
    }

    fun web(provider: String) {
        val url = a.account.let { acc -> try { acc.webLoginUrl() } catch (_: Exception) { null } } ?: return
        a.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("$url&provider=$provider")))
        onClose()
    }

    val scope = androidx.compose.runtime.rememberCoroutineScope()

    // Google: the native account sheet; the browser only when it isn't available on this phone or build.
    fun google() {
        busy = true; msg = ""
        scope.launch {
            val result = GoogleSignIn.signIn(a)
            when (result) {
                is GoogleSignIn.Result.Token -> run({ a.account.signInGoogle(result.idToken) })
                GoogleSignIn.Result.Cancelled -> busy = false
                GoogleSignIn.Result.Unavailable -> { busy = false; web("google") }
            }
        }
    }

    val emailOk = Regex("^[^\\s@]+@[^\\s@]+\\.[^\\s@]{2,}$").matches(email.trim())
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(t("Zaloguj się do Głosay", "Sign in to Glosay")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(onClick = { google() }, modifier = Modifier.fillMaxWidth()) { Text(t("Kontynuuj z Google", "Continue with Google")) }
                OutlinedButton(onClick = { web("apple") }, modifier = Modifier.fillMaxWidth()) { Text(t("Kontynuuj z Apple", "Continue with Apple")) }
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(top = 6.dp)) {
                    SegmentedButton(selected = mode == 0, onClick = { mode = 0; msg = "" }, shape = SegmentedButtonDefaults.itemShape(0, 2)) { Text(t("Hasło", "Password")) }
                    SegmentedButton(selected = mode == 1, onClick = { mode = 1; msg = "" }, shape = SegmentedButtonDefaults.itemShape(1, 2)) { Text(t("Link e-mail", "Email link")) }
                }
                OutlinedTextField(email, { email = it }, singleLine = true, label = { Text("E-mail") }, modifier = Modifier.fillMaxWidth())
                if (mode == 0) {
                    OutlinedTextField(password, { password = it }, singleLine = true, label = { Text(t("Hasło (min. 8 znaków)", "Password (8+ characters)")) },
                        visualTransformation = androidx.compose.ui.text.input.PasswordVisualTransformation(), modifier = Modifier.fillMaxWidth())
                } else if (codeSent) {
                    // Signs in by itself as soon as the link is tapped.
                    LaunchedEffect(Unit) {
                        while (true) {
                            kotlinx.coroutines.delay(3000)
                            val done = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                                try { a.account.verifyCode(email.trim()); a.account.sync(a.data); true } catch (_: Exception) { false }
                            }
                            if (done) { a.refresh(); onClose(); break }
                        }
                    }
                }
                if (msg.isNotEmpty()) Text(msg, color = if (ok) Glos.Ok else Glos.Record, style = MaterialTheme.typography.bodySmall)
                if (mode == 0) TextButton(enabled = !busy && emailOk && password.length >= 8, onClick = { run({ a.account.signUp(email.trim(), password) }) }, contentPadding = PaddingValues(0.dp)) {
                    Text(t("Nie masz konta? Utwórz je", "No account? Create one"))
                }
            }
        },
        confirmButton = {
            Button(enabled = !busy && emailOk && (mode == 1 || mode == 0 && password.length >= 8), onClick = {
                when {
                    mode == 0 -> run({ a.account.signInPassword(email.trim(), password) })
                    !codeSent -> run({ a.account.sendCode(email.trim()); a.main.post { codeSent = true } }, t("Wysłaliśmy link. Kliknij go w e-mailu, a Głosay zaloguje Cię sam.", "We sent a link. Tap it in the email and Glosay signs you in by itself."), close = false)
                    else -> run({ a.account.verifyCode(email.trim()) })
                }
            }) { Text(if (busy) "…" else if (mode == 1 && !codeSent) t("Wyślij link", "Send link") else if (mode == 1) t("Sprawdź", "Check") else t("Zaloguj się", "Sign in")) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(t("Anuluj", "Cancel")) } },
    )
}

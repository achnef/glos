package app.glos

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.revenuecat.purchases.Package
import com.revenuecat.purchases.PackageType
import com.revenuecat.purchases.PurchaseParams
import com.revenuecat.purchases.Purchases
import com.revenuecat.purchases.PurchasesConfiguration
import com.revenuecat.purchases.getOfferingsWith
import com.revenuecat.purchases.logInWith
import com.revenuecat.purchases.purchaseWith
import com.revenuecat.purchases.restorePurchasesWith
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Plan, words used, and Plus in Google Play (through RevenueCat, so it also unlocks iPhone, Mac and Windows). */
@Composable
fun PlanSection(a: MainActivity, tick: Int) {
    val t = a::t
    var info by remember { mutableStateOf<PlanInfo?>(null) }
    var loaded by remember { mutableStateOf(false) }
    var packages by remember { mutableStateOf<List<Package>>(emptyList()) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var reload by remember { mutableStateOf(0) }

    LaunchedEffect(tick, reload) {
        Thread {
            val i = a.account.planInfo()
            val key = if (i?.billing == true && i.accountId != null) a.account.storeKey() else null
            a.main.post {
                info = i; loaded = true
                val uid = i?.accountId
                if (key != null && uid != null) {
                    if (!Purchases.isConfigured) Purchases.configure(PurchasesConfiguration.Builder(a.applicationContext, key).appUserID(uid).build())
                    else if (Purchases.sharedInstance.appUserID != uid) Purchases.sharedInstance.logInWith(uid, onError = {}, onSuccess = { _, _ -> })
                    Purchases.sharedInstance.getOfferingsWith(onError = {}, onSuccess = { o ->
                        packages = (o.current?.availablePackages ?: emptyList()).sortedBy { if (it.packageType == PackageType.ANNUAL) 0 else 1 }
                    })
                }
            }
        }.start()
    }

    /** The store tells our server within seconds; check a few times so the screen shows Plus. */
    fun waitForPlus() {
        Thread {
            repeat(6) {
                val i = a.account.planInfo()
                if (i != null) a.main.post { info = i }
                if (i?.isPaid == true) return@Thread
                Thread.sleep(2000)
            }
        }.start()
    }

    Section {
        val i = info
        Text(t("Twój plan", "Your plan"), style = MaterialTheme.typography.titleMedium)
        if (i == null) {
            Text(if (loaded) t("Nie udało się pobrać planu. Sprawdź internet.", "Couldn't load your plan. Check your connection.") else "…",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 6.dp))
            return@Section
        }
        Text(planName(a, i.plan), style = MaterialTheme.typography.headlineSmall, modifier = Modifier.padding(top = 6.dp))
        i.limit?.takeIf { it > 0 }?.let { limit ->
            LinearProgressIndicator(progress = { (i.words.toFloat() / limit).coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth().padding(top = 10.dp))
        }
        Text(usageText(a, i), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 8.dp))

        if (i.billing && !i.isPaid && packages.isNotEmpty()) {
            Text(t("Przejdź na Plus", "Get Plus"), style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = 16.dp))
            packages.forEach { p ->
                // The one cobalt button on this screen: the yearly plan (60/30/10). Monthly stays outlined ink.
                val annual = p.packageType == PackageType.ANNUAL
                val buy = {
                    busy = true
                    Purchases.sharedInstance.purchaseWith(PurchaseParams.Builder(a, p).build(),
                        onError = { _, cancelled -> busy = false; if (!cancelled) message = t("Zakup się nie udał. Nic nie zostało pobrane.", "The purchase didn't go through. You weren't charged.") },
                        onSuccess = { _, _ -> busy = false; message = t("Dziękujemy! Plus jest aktywny na wszystkich Twoich urządzeniach.", "Thank you! Plus is active on all your devices."); waitForPlus() })
                }
                val label: @Composable RowScope.() -> Unit = {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(if (annual) t("Plus na rok", "Plus yearly") else t("Plus na miesiąc", "Plus monthly"), fontWeight = FontWeight.SemiBold)
                            if (annual) Text(t("2 miesiące gratis", "2 months free"), style = MaterialTheme.typography.bodySmall)
                        }
                        Text(p.product.price.formatted, fontWeight = FontWeight.SemiBold)
                    }
                }
                val mod = Modifier.fillMaxWidth().padding(top = 8.dp)
                if (annual) Button(
                    onClick = buy, enabled = !busy, modifier = mod,
                    colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.tertiary, contentColor = MaterialTheme.colorScheme.onTertiary),
                    content = label,
                ) else OutlinedButton(onClick = buy, enabled = !busy, modifier = mod, content = label)
            }
            Text(t("Dyktowanie bez limitu* na Androidzie, iPhonie, Macu i Windows. Subskrypcja odnawia się sama; anulujesz ją w Google Play.\n* Po 100 000 słów w miesiącu dyktowanie działa wolniej, po 170 000 wraca od 1. dnia następnego miesiąca.",
                   "Unlimited dictation* on Android, iPhone, Mac and Windows. The subscription renews automatically; cancel it in Google Play.\n* After 100,000 words in a month dictation is slower; after 170,000 it resumes on the 1st of the next month."),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 10.dp))
        }

        if (i.billing) {
            Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (i.isPaid) TextButton(onClick = { open(a, "https://play.google.com/store/account/subscriptions?package=${a.packageName}") }) { Text(t("Zarządzaj", "Manage")) }
                if (Purchases.isConfigured) TextButton(onClick = {
                    busy = true
                    Purchases.sharedInstance.restorePurchasesWith(
                        onError = { busy = false; message = t("Nie udało się przywrócić zakupów.", "Couldn't restore purchases.") },
                        onSuccess = { c ->
                            busy = false
                            message = if (c.entitlements["plus"]?.isActive == true) { waitForPlus(); t("Przywrócono Plus.", "Plus restored.") }
                                      else t("Nie znaleziono zakupów na tym koncie Google.", "No purchases found for this Google account.")
                        })
                }, enabled = !busy) { Text(t("Przywróć", "Restore")) }
                TextButton(onClick = { open(a, a.account.site() + "/terms.html") }) { Text(t("Regulamin", "Terms")) }
            }
        }
        message?.let { Text(it, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(top = 6.dp)) }
        if (!i.billing) TextButton(onClick = { reload++ }, modifier = Modifier.padding(top = 2.dp)) { Text(t("Odśwież", "Refresh")) }
    }
}

private fun open(a: MainActivity, url: String) {
    try { a.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } catch (_: Exception) {}
}

private fun planName(a: MainActivity, plan: String): String = when (plan) {
    "plus" -> "Plus"
    "team" -> a.t("Zespoły", "Teams")
    "trial" -> a.t("Próba", "Trial")
    "beta" -> "Beta"
    "code" -> a.t("Kod bety", "Beta code")
    else -> a.t("Darmowy", "Free")
}

private fun usageText(a: MainActivity, i: PlanInfo): String {
    val t = a::t
    val limit = i.limit ?: return t("Za darmo i bez limitu w czasie bety", "Free and unlimited during the beta")
    val loc = Locale(UIText.language(a))
    val date = i.resets?.let { DateTimeFormatter.ofPattern("d MMMM", loc).withZone(ZoneId.systemDefault()).format(it) } ?: ""
    val n = String.format(loc, "%,d", i.words); val l = String.format(loc, "%,d", limit)
    var s = when (i.period) {
        "month" -> t("$n z $l słów z pełną szybkością w tym miesiącu", "$n of $l words at full speed this month")
        "trial" -> t("$n z $l słów próby · do $date", "$n of $l trial words · until $date")
        else -> t("$n z $l słów w tym tygodniu", "$n of $l words this week")
    }
    s = when (i.phase) {
        "slow" -> s + t(". Dyktowanie działa wolniej do $date.", ". Dictation is slower until $date.")
        "paused" -> s + t(". Limit wykorzystany, dyktowanie wróci $date.", ". Limit reached; dictation resumes $date.")
        else -> if (i.warn) t("Wykorzystano 80%: ", "80% used: ") + s else s
    }
    return s
}

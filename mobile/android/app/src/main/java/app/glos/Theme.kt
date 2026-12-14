package app.glos

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

object Glos {
    val Paper = Color(0xFFF3F3EF)
    val PaperNight = Color(0xFF141413)
    val Card = Color(0xFFFFFFFF)
    val CardNight = Color(0xFF262624)
    val Ink = Color(0xFF141413)
    val InkNight = Color(0xFFF3F3EF)
    /// Głos cobalt, soft.
    val Lavender = Color(0xFFE6EBFF)
    val LavenderNight = Color(0xFF262F5C)
    val Ember = Color(0xFF3355FF)
    val Cobalt = Color(0xFF3355FF)
    val CobaltDeep = Color(0xFF1F33B8)
    val CobaltSoft = Color(0xFFEEF1FF)
    val Night = Color(0xFF0B1020)
    val Night2 = Color(0xFF141B33)
    val Accent = Color(0xFF8EA0FF)
    val Ok = Color(0xFF12A26B)
}

@Composable
fun GlosTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val colors = if (dark) darkColorScheme(
        primary = Glos.InkNight, onPrimary = Glos.PaperNight, primaryContainer = Glos.LavenderNight, onPrimaryContainer = Glos.InkNight,
        background = Glos.PaperNight, onBackground = Glos.InkNight, surface = Glos.PaperNight, onSurface = Glos.InkNight,
        surfaceVariant = Glos.CardNight, onSurfaceVariant = Color(0xFFB5B4AE), surfaceContainer = Glos.CardNight,
        surfaceContainerHigh = Color(0xFF302F2C), outline = Color(0xFF4A4945), outlineVariant = Color(0xFF33322F),
        secondaryContainer = Glos.LavenderNight, onSecondaryContainer = Glos.InkNight,
    ) else lightColorScheme(
        primary = Glos.Ink, onPrimary = Color.White, primaryContainer = Glos.Lavender, onPrimaryContainer = Glos.Ink,
        background = Glos.Paper, onBackground = Glos.Ink, surface = Glos.Paper, onSurface = Glos.Ink,
        surfaceVariant = Glos.Card, onSurfaceVariant = Color(0xFF5E5D59), surfaceContainer = Glos.Card,
        surfaceContainerHigh = Color.White, outline = Color(0xFFD5D4CE), outlineVariant = Color(0xFFE6E5DF),
        secondaryContainer = Glos.Lavender, onSecondaryContainer = Glos.Ink,
    )
    val base = Typography()
    val type = base.copy(
        // Serif display type for big headings, like a notebook.
        displaySmall = base.displaySmall.copy(fontFamily = FontFamily.Serif, fontWeight = FontWeight.Normal),
        headlineMedium = base.headlineMedium.copy(fontFamily = FontFamily.Serif, fontWeight = FontWeight.Normal),
        headlineSmall = base.headlineSmall.copy(fontFamily = FontFamily.Serif, fontWeight = FontWeight.Normal),
        titleLarge = base.titleLarge.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.3).sp),
        titleMedium = base.titleMedium.copy(fontWeight = FontWeight.SemiBold),
        labelLarge = TextStyle(fontWeight = FontWeight.SemiBold, fontSize = 15.sp),
    )
    MaterialTheme(colorScheme = colors, typography = type, content = content)
}

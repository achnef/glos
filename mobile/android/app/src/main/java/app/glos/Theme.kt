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

/** Colours outside the Material scheme, for the current light or dark mode. All come from [Tokens]. */
object Glos {
    val Ok: Color @Composable get() = Tokens.success.pick(isSystemInDarkTheme())
    val Record: Color @Composable get() = Tokens.record.pick(isSystemInDarkTheme())
    val Listen: Color @Composable get() = Tokens.listen.pick(isSystemInDarkTheme())
    val Warning: Color @Composable get() = Tokens.warning.pick(isSystemInDarkTheme())
}

@Composable
fun GlosTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    fun c(p: Tokens.Pair) = p.pick(dark)
    val scheme = if (dark) darkColorScheme() else lightColorScheme()
    val colors = scheme.copy(
        // Actions are ink, like the other Glosay apps; cobalt is for listening.
        primary = c(Tokens.brand), onPrimary = c(Tokens.onBrand),
        primaryContainer = c(Tokens.brandSoft), onPrimaryContainer = c(Tokens.ink),
        secondaryContainer = c(Tokens.brandSoft), onSecondaryContainer = c(Tokens.ink),
        // Cobalt: listening and the one main button per screen. Text on it: white (light) / ink (dark).
        tertiary = c(Tokens.listen), onTertiary = c(Tokens.onBrand),
        background = c(Tokens.surface), onBackground = c(Tokens.ink),
        surface = c(Tokens.surface), onSurface = c(Tokens.ink),
        surfaceVariant = c(Tokens.surfaceRaised), onSurfaceVariant = c(Tokens.inkMuted),
        surfaceContainer = c(Tokens.surfaceRaised), surfaceContainerHigh = c(Tokens.surfaceHigh),
        outline = c(Tokens.lineStrong), outlineVariant = c(Tokens.line),
        error = c(Tokens.record), errorContainer = c(Tokens.recordSoft), onError = Color.White,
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

package app.glos

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

object Glos {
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
        primary = Glos.Cobalt, onPrimary = Color.White, primaryContainer = Color(0xFF1A2450), onPrimaryContainer = Glos.Accent,
        background = Glos.Night, onBackground = Color(0xFFEEF1FA), surface = Glos.Night, onSurface = Color(0xFFEEF1FA),
        surfaceVariant = Glos.Night2, onSurfaceVariant = Color(0xFF9AA3BD), surfaceContainer = Glos.Night2,
        surfaceContainerHigh = Color(0xFF1C2442), outline = Color(0xFF2A3456), outlineVariant = Color(0xFF222B47),
        secondaryContainer = Color(0xFF1A2450), onSecondaryContainer = Glos.Accent,
    ) else lightColorScheme(
        primary = Glos.Cobalt, onPrimary = Color.White, primaryContainer = Glos.CobaltSoft, onPrimaryContainer = Color(0xFF1A2A8F),
        background = Color(0xFFF5F7FC), onBackground = Glos.Night, surface = Color(0xFFF5F7FC), onSurface = Glos.Night,
        surfaceVariant = Color.White, onSurfaceVariant = Color(0xFF555E72), surfaceContainer = Color.White,
        surfaceContainerHigh = Color.White, outline = Color(0xFFC9D0E0), outlineVariant = Color(0xFFE3E7F0),
        secondaryContainer = Glos.CobaltSoft, onSecondaryContainer = Color(0xFF1A2A8F),
    )
    val base = Typography()
    val type = base.copy(
        displaySmall = base.displaySmall.copy(fontWeight = FontWeight.Bold, letterSpacing = (-1).sp),
        headlineMedium = base.headlineMedium.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.6).sp),
        headlineSmall = base.headlineSmall.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.4).sp),
        titleLarge = base.titleLarge.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.3).sp),
        titleMedium = base.titleMedium.copy(fontWeight = FontWeight.SemiBold),
        labelLarge = TextStyle(fontWeight = FontWeight.SemiBold, fontSize = 15.sp),
    )
    MaterialTheme(colorScheme = colors, typography = type, content = content)
}

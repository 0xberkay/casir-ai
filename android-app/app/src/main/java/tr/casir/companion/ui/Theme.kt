package tr.casir.companion.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

object CasirColors {
    val Background = Color(0xFF0B1F14)      // deep forest
    val Surface = Color(0xFF14301F)         // card surface
    val SurfaceAlt = Color(0xFF1B3D29)      // raised / selected
    val Lime = Color(0xFFB7F04A)            // primary accent
    val LimeDeep = Color(0xFF7FBF2E)
    val Leaf = Color(0xFF4ADE80)            // secondary green
    val OnDark = Color(0xFFEAF7EC)          // primary text
    val Muted = Color(0xFF9DBCA6)           // secondary text
    val DarkText = Color(0xFF12271A)        // text on lime
    val Danger = Color(0xFFFFB020)
    val Line = Color(0x1AEAF7EC)            // hairline borders on dark
}

private val CasirDarkScheme = darkColorScheme(
    primary = CasirColors.Lime,
    onPrimary = CasirColors.DarkText,
    secondary = CasirColors.Leaf,
    onSecondary = CasirColors.DarkText,
    background = CasirColors.Background,
    onBackground = CasirColors.OnDark,
    surface = CasirColors.Surface,
    onSurface = CasirColors.OnDark,
    surfaceVariant = CasirColors.SurfaceAlt,
    onSurfaceVariant = CasirColors.Muted,
    outline = CasirColors.Line,
)

@Composable
fun CasirTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = CasirDarkScheme, content = content)
}

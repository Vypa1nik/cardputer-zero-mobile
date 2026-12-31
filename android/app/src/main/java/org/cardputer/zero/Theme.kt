package org.cardputer.zero

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color

internal val liveIndicator = Color(0xFF77D69A)
internal val displayBackground = Color.Black
private val night = Color(0xFF09090C)
private val orange = Color(0xFFFF821B)
private val remoteColors = darkColorScheme(
    primary = orange, onPrimary = Color.Black, primaryContainer = Color(0xFF512600),
    secondary = Color(0xFFFFB373), secondaryContainer = Color(0xFF432711),
    onSecondaryContainer = orange, background = night, surface = Color(0xFF131316),
    surfaceContainer = Color(0xFF18181C), surfaceVariant = Color(0xFF212126),
    onSurface = Color(0xFFF7F6F4), onSurfaceVariant = Color(0xFFB7B6BF),
    outline = Color(0xFF757580), outlineVariant = Color(0xFF37373D),
)

@Composable
internal fun ZeroTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = remoteColors) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background, content = content)
    }
}

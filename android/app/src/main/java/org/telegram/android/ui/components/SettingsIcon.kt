package org.telegram.android.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.telegram.android.ui.icons.TelegramIcon
import org.telegram.android.ui.icons.TelegramIconSpec

/** The palette `PresentationResourcesSettings` draws its 30pt gradient tiles from. */
object SettingsIconColors {
    val red = Color(0xFFFF453A)
    val green = Color(0xFF34C759)
    val blue = Color(0xFF0A84FF)
    val lightBlue = Color(0xFF32ADE6)
    val teal = Color(0xFF00C7BE)
    val orange = Color(0xFFFF9F0A)
    val purple = Color(0xFFAF52DE)
    val gray = Color(0xFF8E8E93)
    val violet = Color(0xFF5E5CE6)
}

/**
 * `renderSettingsIcon`: a 30pt tile, a linear gradient from the bottom-right to the
 * top-left corner, an 8pt corner radius and the white glyph on top.
 */
@Composable
fun SettingsIcon(
    spec: TelegramIconSpec,
    color: Color,
    modifier: Modifier = Modifier,
    size: Dp = 30.dp,
) {
    Box(modifier = modifier.size(size).clip(RoundedCornerShape(8.dp)).background(color), contentAlignment = Alignment.Center) {
        TelegramIcon(spec = spec, tint = Color.White, size = size * 0.6f)
    }
}

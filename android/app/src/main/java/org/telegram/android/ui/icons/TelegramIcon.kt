package org.telegram.android.ui.icons

import androidx.compose.foundation.Image
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.graphics.vector.PathFillType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.size

/**
 * Compiles the PDF-derived path data of [spec] into an [ImageVector] exactly once.
 * The viewport equals the PDF MediaBox, so an icon drawn at [TelegramIconSpec.size] dp
 * is pixel-identical to the iOS asset.
 */
fun buildIconVector(spec: TelegramIconSpec): ImageVector {
    val builder = ImageVector.Builder(
        name = spec.pathData.hashCode().toString(),
        defaultWidth = spec.size.dp,
        defaultHeight = spec.size.dp,
        viewportWidth = spec.size,
        viewportHeight = spec.size,
    )
    val parser = PathParser()
    builder.addPath(
        pathData = parser.parsePathString(spec.pathData).toNodes(),
        pathFillType = if (spec.evenOdd) PathFillType.EvenOdd else PathFillType.NonZero,
        fill = SolidColor(Color.Black),
    )
    return builder.build()
}

/** An iOS-shaped icon, tinted with [tint] (template rendering, like `generateTintedImage` on iOS). */
@Composable
fun TelegramIcon(
    spec: TelegramIconSpec,
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = spec.size.dp,
) {
    val vector = remember(spec) { buildIconVector(spec) }
    Image(
        painter = rememberVectorPainter(vector),
        contentDescription = null,
        modifier = modifier.size(size),
        colorFilter = ColorFilter.tint(tint),
        contentScale = ContentScale.Fit,
    )
}

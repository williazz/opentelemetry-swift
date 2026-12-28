// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

package io.opentelemetry.sessionreplay.compose

import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Draws a [Painter] with its colour filter, at its intrinsic size or else its layout size. */
internal class PainterImageSource(
    private val painter: Painter,
    private val colorFilter: ColorFilter?,
    private val layoutSize: Size,
    private val density: Density,
) : ReplayImageSource {
    override val identity: Any = PainterKey(painter, colorFilter)

    override fun render(maximumDimension: Int): ImageBitmap? {
        val intrinsic = painter.intrinsicSize
        val source = if (intrinsic.isSpecified() && intrinsic.width > 0 && intrinsic.height > 0) intrinsic else layoutSize
        if (source.width <= 0f || source.height <= 0f || !source.width.isFinite() || !source.height.isFinite()) return null
        val scale = min(1f, maximumDimension / max(source.width, source.height))
        val width = max(1, (source.width * scale).roundToInt())
        val height = max(1, (source.height * scale).roundToInt())
        val bitmap = ImageBitmap(width, height)
        CanvasDrawScope().draw(density, LayoutDirection.Ltr, Canvas(bitmap), Size(width.toFloat(), height.toFloat())) {
            with(painter) { draw(size, colorFilter = colorFilter) }
        }
        return bitmap
    }

    private fun Size.isSpecified(): Boolean = this != Size.Unspecified

    private data class PainterKey(val painter: Painter, val colorFilter: ColorFilter?)
}

/** Unpremultiplied RGBA bytes of [bitmap]. */
internal fun rgbaBytes(bitmap: ImageBitmap): ByteArray {
    val pixels = IntArray(bitmap.width * bitmap.height)
    bitmap.readPixels(pixels)
    val bytes = ByteArray(pixels.size * 4)
    for (i in pixels.indices) {
        val argb = pixels[i]
        bytes[i * 4] = (argb shr 16).toByte()
        bytes[i * 4 + 1] = (argb shr 8).toByte()
        bytes[i * 4 + 2] = argb.toByte()
        bytes[i * 4 + 3] = (argb ushr 24).toByte()
    }
    return bytes
}

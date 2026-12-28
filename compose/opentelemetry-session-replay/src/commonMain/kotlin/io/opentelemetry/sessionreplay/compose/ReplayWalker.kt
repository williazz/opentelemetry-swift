// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

// The layout tree (LayoutNode, its children and its coordinators' layer alpha) has no public API;
// this file is the only one that reads Compose UI internals.
@file:Suppress("INVISIBLE_MEMBER", "INVISIBLE_REFERENCE")

package io.opentelemetry.sessionreplay.compose

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendModeColorFilter
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.LinearGradient
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.RadialGradient
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.SweepGradient
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.ModifierInfo
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.node.LayoutNode
import androidx.compose.ui.platform.InspectableValue
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsConfiguration
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.ResolvedTextDirection
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.isSpecified

/** The root of one Compose layout tree, as [Modifier.sessionReplayRoot] finds it. */
public class ReplayRoot internal constructor(internal val node: LayoutNode) {
    /** Pixels per point of the tree's layout, the scale from layout pixels to host points. */
    public val density: Float get() = (node.owner?.density ?: node.density).density
}

/**
 * Walks a Compose layout tree in paint order and describes what it draws as wireframes, in points
 * relative to the root: backgrounds and borders with their shapes, text with its style from the
 * text layout, images drawn by `Modifier.paint`, and clips and layer alpha. Text fields carry the
 * input role and password fields the secure role, so native masking treats them as it treats
 * UIKit text inputs.
 *
 * Reads backgrounds through Compose's inspector values, which `Modifier.background` records only
 * while [androidx.compose.ui.platform.isDebugInspectorInfoEnabled] is set when the modifier is
 * created; [SessionReplayCapture] sets it before its content composes.
 */
public class ReplayWalker(public val maximumWireframes: Int = 3000) {
    private val wireframes = ArrayList<ReplayWireframe>()
    private lateinit var rootCoordinates: LayoutCoordinates
    private lateinit var density: Density
    private var scale = 1f
    private var viewport = Rect.Zero

    /** The wireframes [root] draws, back to front. */
    public fun walk(root: ReplayRoot): List<ReplayWireframe> {
        wireframes.clear()
        val node = root.node
        if (!node.isAttached || !node.isPlaced) return emptyList()
        rootCoordinates = node.coordinates.findRootCoordinates()
        density = node.owner?.density ?: node.density
        scale = density.density
        val size = rootCoordinates.size
        viewport = Rect(0f, 0f, size.width.toFloat(), size.height.toFloat())
        visit(node, Scope(), 1f)
        return ArrayList(wireframes)
    }

    private class Scope(
        val privacy: ReplayPrivacyOverride? = null,
        val minimumRole: ReplayTextRole = ReplayTextRole.None,
    )

    private fun visit(node: LayoutNode, outer: Scope, parentOpacity: Float) {
        if (wireframes.size >= maximumWireframes) return
        if (!node.isPlaced || node.isDeactivated) return
        val opacity = parentOpacity * layerAlpha(node)
        if (opacity <= 0.004f) return
        val infos = node.getModifierInfo()
        var scope = outer
        for (info in infos) {
            val modifier = info.modifier
            if (modifier is ReplayPrivacyElement) {
                if (modifier.mode == ReplayPrivacyOverride.Hide) {
                    hide(node, info.coordinates, opacity)
                    return
                }
                scope = Scope(modifier.mode, scope.minimumRole)
            }
        }
        val config = node.semanticsConfiguration
        if (config != null) {
            val role = when {
                config.contains(SemanticsProperties.Password) -> ReplayTextRole.Secure
                config.contains(SemanticsProperties.EditableText) -> ReplayTextRole.Input
                else -> ReplayTextRole.None
            }
            if (role.ordinal > scope.minimumRole.ordinal) scope = Scope(scope.privacy, role)
        }

        val nodeBounds = bounds(node.coordinates) ?: return
        if (nodeBounds.second.isEmpty && !nodeBounds.first.isEmpty) return

        var drewImage = false
        var layerClip: LayerClip? = null
        infos.forEachIndexed { index, info ->
            layerClip = layerClip(info) ?: layerClip
            drewImage = drawModifier(node, index, info, scope, opacity, layerClip) || drewImage
        }
        if (config != null) {
            drawText(node, config, scope, opacity)
            if (!drewImage && config.getOrNull(SemanticsProperties.Role) == Role.Image) {
                val (frame, clip) = nodeBounds
                emit(node, IMAGE_SLOT, ReplayWireframeKind.Image, frame, clip, scope, opacity, label = "fill")
            }
        }
        node.zSortedChildren.forEach { child -> visit(child, scope, opacity) }
    }

    /** The product of the alpha of every layer between the node's outer and inner bounds. */
    private fun layerAlpha(node: LayoutNode): Float {
        var alpha = 1f
        var coordinator: androidx.compose.ui.node.NodeCoordinator? = node.outerCoordinator
        while (coordinator != null) {
            alpha *= coordinator.alpha
            if (coordinator === node.innerCoordinator) break
            coordinator = coordinator.wrapped
        }
        return alpha
    }

    /** A rounded shape a graphics layer clips its node to, as Modifier.clip sets it. */
    private class LayerClip(val shape: Shape, val size: IntSize)

    private fun layerClip(info: ModifierInfo): LayerClip? {
        val value = info.modifier as? InspectableValue ?: return null
        if (value.nameFallback != "graphicsLayer") return null
        val properties = properties(value)
        if (properties["clip"] != true) return null
        val shape = properties["shape"] as? Shape ?: return null
        return if (shape === RectangleShape) null else LayerClip(shape, info.coordinates.size)
    }

    /** The modifier's own shape, or the shape an enclosing clip of the same size rounds it to. */
    private fun shapeOf(properties: Map<String, Any?>, coordinates: LayoutCoordinates, layerClip: LayerClip?): Shape {
        val own = properties["shape"] as? Shape ?: RectangleShape
        return if (own === RectangleShape && layerClip != null && layerClip.size == coordinates.size) layerClip.shape else own
    }

    private fun drawModifier(node: LayoutNode, index: Int, info: ModifierInfo, scope: Scope, opacity: Float, layerClip: LayerClip?): Boolean {
        val value = info.modifier as? InspectableValue ?: return false
        when (value.nameFallback) {
            "background" -> {
                val properties = properties(value)
                val shape = shapeOf(properties, info.coordinates, layerClip)
                val alpha = (properties["alpha"] as? Float) ?: 1f
                val color = (properties["color"] as? Color)
                    ?: (value.valueOverride as? Color)
                    ?: (properties["brush"] as? Brush)?.let(::brushColor)
                    ?: return false
                shape(node, index, info.coordinates, scope, opacity, shape, background = color.copy(alpha = color.alpha * alpha))
            }
            "border" -> {
                val properties = properties(value)
                val width = (properties["width"] as? Dp)?.value ?: return false
                val shape = shapeOf(properties, info.coordinates, layerClip)
                val color = (properties["color"] as? Color) ?: (properties["brush"] as? Brush)?.let(::brushColor) ?: return false
                shape(node, index, info.coordinates, scope, opacity, shape, border = color, borderWidth = width)
            }
            "paint" -> {
                val properties = properties(value)
                val painter = properties["painter"] as? Painter ?: return false
                val (frame, clip) = bounds(info.coordinates) ?: return false
                val colorFilter = properties["colorFilter"] as? ColorFilter
                val alpha = (properties["alpha"] as? Float) ?: 1f
                val contentScale = properties["contentScale"] as? ContentScale
                val tint = (colorFilter as? BlendModeColorFilter)?.color
                val size = info.coordinates.size
                emit(
                    node, IMAGE_SLOT + index * SLOTS, ReplayWireframeKind.Image, frame, clip, scope, opacity * alpha,
                    background = tint?.let(::rgba),
                    label = if (contentScale == ContentScale.Crop || contentScale == ContentScale.FillBounds) "fill" else "fit",
                    image = PainterImageSource(painter, colorFilter, Size(size.width.toFloat(), size.height.toFloat()), density),
                )
                return true
            }
        }
        return false
    }

    private fun shape(
        node: LayoutNode,
        index: Int,
        coordinates: LayoutCoordinates,
        scope: Scope,
        opacity: Float,
        shape: Shape,
        background: Color? = null,
        border: Color? = null,
        borderWidth: Float = 0f,
    ) {
        val fills = background != null && background.alpha > 0.01f
        val borders = border != null && border.alpha > 0.01f && borderWidth > 0f
        if (!fills && !borders) return
        val (frame, clip) = bounds(coordinates) ?: return
        val size = coordinates.size
        val radius = cornerRadius(shape, Size(size.width.toFloat(), size.height.toFloat()))
        emit(
            node, SHAPE_SLOT + index * SLOTS, ReplayWireframeKind.Shape, frame, clip, scope, opacity,
            background = if (fills) rgba(background!!) else null,
            borderColor = if (borders) rgba(border!!) else null,
            borderWidth = if (borders) borderWidth else 0f,
            cornerRadius = radius,
        )
    }

    private fun drawText(node: LayoutNode, config: SemanticsConfiguration, scope: Scope, opacity: Float) {
        val editable = config.getOrNull(SemanticsProperties.EditableText)
        val texts = config.getOrNull(SemanticsProperties.Text)
        if (editable == null && texts.isNullOrEmpty()) return
        val getLayout = config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action ?: return
        val results = ArrayList<TextLayoutResult>(1)
        val layout = runCatching { if (getLayout(results)) results.firstOrNull() else null }.getOrNull() ?: return
        val value = editable?.text ?: layout.layoutInput.text.text
        if (value.isBlank() && editable == null) return
        val coordinates = textCoordinates(node, layout)
        val (frame, clip) = bounds(coordinates) ?: return
        val style = layout.layoutInput.style
        val color = style.color.takeIf { it.isSpecified } ?: style.brush?.let(::brushColor)
        val fontSize = textSize(style.fontSize, layout.layoutInput.density)
        val role = if (scope.minimumRole.ordinal > ReplayTextRole.Display.ordinal) scope.minimumRole else ReplayTextRole.Display
        emit(
            node, TEXT_SLOT, ReplayWireframeKind.Text, frame, clip, scope, opacity,
            role = role,
            text = ReplayText(
                value = value,
                fontSize = fontSize,
                color = color?.let(::rgba),
                isBold = (style.fontWeight ?: FontWeight.Normal).weight >= 600,
                alignment = alignment(style.textAlign, layout.layoutInput.layoutDirection, layout),
                isTopAligned = false,
                maximumLines = layout.lineCount,
                family = family(style.fontFamily),
            ),
        )
    }

    /** The coordinates the text draws in: the innermost modifier's box with the layout's size. */
    private fun textCoordinates(node: LayoutNode, layout: TextLayoutResult): LayoutCoordinates {
        val infos = node.getModifierInfo()
        for (i in infos.indices.reversed()) {
            val coordinates = infos[i].coordinates
            if (coordinates.size == layout.size) return coordinates
        }
        return node.coordinates
    }

    private fun hide(node: LayoutNode, coordinates: LayoutCoordinates, opacity: Float) {
        val (frame, clip) = bounds(coordinates) ?: return
        wireframes.add(
            ReplayWireframe(
                key = key(node, HIDE_SLOT), kind = ReplayWireframeKind.Placeholder, frame = frame,
                clip = clipIfClipped(frame, clip), background = 0xE6E6E6FF.toInt(), opacity = opacity,
                privacy = ReplayPrivacyOverride.Hide, label = "hidden",
            )
        )
    }

    private fun emit(
        node: LayoutNode,
        slot: Int,
        kind: ReplayWireframeKind,
        frame: Rect,
        clip: Rect,
        scope: Scope,
        opacity: Float,
        background: Int? = null,
        borderColor: Int? = null,
        borderWidth: Float = 0f,
        cornerRadius: Float = 0f,
        text: ReplayText? = null,
        role: ReplayTextRole = ReplayTextRole.None,
        label: String? = null,
        image: ReplayImageSource? = null,
    ) {
        if (wireframes.size >= maximumWireframes) return
        wireframes.add(
            ReplayWireframe(
                key = key(node, slot), kind = kind, frame = frame, clip = clipIfClipped(frame, clip),
                background = background, borderColor = borderColor, borderWidth = borderWidth,
                cornerRadius = cornerRadius, opacity = opacity, text = text, role = role, privacy = scope.privacy,
                label = label, image = image,
            )
        )
    }

    private fun key(node: LayoutNode, slot: Int): Long =
        ((node.semanticsId.toLong() shl KEY_SHIFT) or (slot.toLong() and KEY_SLOT_MASK)) and 0xFFFFFFFFL

    /** The frame and the visible part of [coordinates] in root points, or `null` when detached. */
    private fun bounds(coordinates: LayoutCoordinates): Pair<Rect, Rect>? {
        if (!coordinates.isAttached) return null
        val frame = rootCoordinates.localBoundingBoxOf(coordinates, clipBounds = false)
        val clip = rootCoordinates.localBoundingBoxOf(coordinates, clipBounds = true).intersect(viewport)
        return points(frame) to points(clip)
    }

    private fun points(rect: Rect): Rect = Rect(rect.left / scale, rect.top / scale, rect.right / scale, rect.bottom / scale)

    private fun clipIfClipped(frame: Rect, clip: Rect): Rect? {
        val epsilon = 0.01f
        val clipped = clip.left > frame.left + epsilon || clip.top > frame.top + epsilon ||
            clip.right < frame.right - epsilon || clip.bottom < frame.bottom - epsilon
        return if (clipped) clip else null
    }

    private fun cornerRadius(shape: Shape, size: Size): Float {
        if (shape === RectangleShape || size.isEmpty()) return 0f
        return when (val outline = runCatching { shape.createOutline(size, LayoutDirection.Ltr, density) }.getOrNull()) {
            is Outline.Rounded -> outline.roundRect.topLeftCornerRadius.x / scale
            else -> 0f
        }
    }

    private fun textSize(size: TextUnit, layoutDensity: Density): Float {
        val sp = if (size.isSpecified && size.isSp) size.value else 14f
        return sp * layoutDensity.fontScale
    }

    private fun alignment(align: TextAlign, direction: LayoutDirection, layout: TextLayoutResult): ReplayTextAlignment {
        val rtl = layout.lineCount > 0 && layout.getParagraphDirection(0) == ResolvedTextDirection.Rtl ||
            direction == LayoutDirection.Rtl
        return when (align) {
            TextAlign.Center -> ReplayTextAlignment.Center
            TextAlign.Right -> ReplayTextAlignment.Right
            TextAlign.End -> if (rtl) ReplayTextAlignment.Left else ReplayTextAlignment.Right
            TextAlign.Left, TextAlign.Justify -> ReplayTextAlignment.Left
            else -> if (rtl) ReplayTextAlignment.Right else ReplayTextAlignment.Left
        }
    }

    private fun family(family: FontFamily?): ReplayFontFamily = when (family) {
        FontFamily.Serif -> ReplayFontFamily.Serif
        FontFamily.Monospace -> ReplayFontFamily.Mono
        else -> ReplayFontFamily.SansSerif
    }

    private fun properties(value: InspectableValue): Map<String, Any?> {
        val map = HashMap<String, Any?>()
        for (element in value.inspectableElements) map[element.name] = element.value
        return map
    }

    internal companion object {
        const val SLOTS = 4
        const val SHAPE_SLOT = 0
        const val TEXT_SLOT = 1
        const val IMAGE_SLOT = 2
        const val HIDE_SLOT = 3
        const val KEY_SHIFT = 6
        const val KEY_SLOT_MASK = (1L shl KEY_SHIFT) - 1

        /** 0xRRGGBBAA. */
        fun rgba(color: Color): Int {
            val argb = color.toArgb()
            return ((argb and 0xFFFFFF) shl 8) or (argb ushr 24)
        }

        /** A solid brush's colour, or a gradient's mean colour. */
        fun brushColor(brush: Brush): Color? {
            val colors: List<Color> = when (brush) {
                is SolidColor -> return brush.value
                is LinearGradient -> brush.colors
                is RadialGradient -> brush.colors
                is SweepGradient -> brush.colors
                else -> return null
            }
            if (colors.isEmpty()) return null
            return Color(
                red = colors.sumOf { it.red.toDouble() }.toFloat() / colors.size,
                green = colors.sumOf { it.green.toDouble() }.toFloat() / colors.size,
                blue = colors.sumOf { it.blue.toDouble() }.toFloat() / colors.size,
                alpha = colors.sumOf { it.alpha.toDouble() }.toFloat() / colors.size,
            )
        }
    }
}

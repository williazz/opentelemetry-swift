// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

package io.opentelemetry.sessionreplay.compose

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.ImageBitmap

/** What a wireframe draws, as `Wireframe.Kind` in OpenTelemetry Swift. */
public enum class ReplayWireframeKind { Shape, Text, Image, Placeholder }

/** What kind of text a wireframe carries, which decides how native masking treats it. */
public enum class ReplayTextRole { None, Display, Input, Secure }

public enum class ReplayTextAlignment { Left, Center, Right }

/** The generic family of a font; only the generic family leaves the app, never a font name. */
public enum class ReplayFontFamily { SansSerif, Serif, Mono, Rounded }

/** How replay treats a subtree, as `UIView.sessionReplayPrivacy` does for UIKit views. */
public enum class ReplayPrivacyOverride {
    /** Masks all text and draws images as placeholders. */
    Mask,

    /** Sends text as shown and images as the native configuration allows. */
    Unmask,

    /** Draws the subtree as one empty placeholder and captures nothing inside it. */
    Hide,
}

public data class ReplayText(
    val value: String,
    val fontSize: Float,
    /** 0xRRGGBBAA. */
    val color: Int? = null,
    val isBold: Boolean = false,
    val alignment: ReplayTextAlignment = ReplayTextAlignment.Left,
    val isTopAligned: Boolean = true,
    /** The most lines the text wraps to; 0 means no limit. */
    val maximumLines: Int = 0,
    val family: ReplayFontFamily = ReplayFontFamily.SansSerif,
)

/** One drawable box, in points of the Compose host view. */
public data class ReplayWireframe(
    /** Unique in a capture, below 2³², and stable while its element stays placed. */
    val key: Long,
    val kind: ReplayWireframeKind,
    val frame: Rect,
    /** The visible part of [frame] when ancestors clip it. */
    val clip: Rect? = null,
    /** 0xRRGGBBAA. */
    val background: Int? = null,
    val borderColor: Int? = null,
    val borderWidth: Float = 0f,
    val cornerRadius: Float = 0f,
    val opacity: Float = 1f,
    val text: ReplayText? = null,
    val role: ReplayTextRole = ReplayTextRole.None,
    val privacy: ReplayPrivacyOverride? = null,
    val label: String? = null,
    /** Pixels for an image wireframe, read back only when the native side sends image content. */
    val image: ReplayImageSource? = null,
)

/** Something that can draw an image wireframe's pixels into a bitmap, identified for caching. */
public interface ReplayImageSource {
    /** Identity of what is drawn, so a source drawn before is sent once. */
    public val identity: Any

    /** Draws into a new bitmap at most [maximumDimension] pixels on its longest edge, or `null`. */
    public fun render(maximumDimension: Int): ImageBitmap?
}

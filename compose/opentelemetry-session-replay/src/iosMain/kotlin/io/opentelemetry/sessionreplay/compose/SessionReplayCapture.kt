// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

package io.opentelemetry.sessionreplay.compose

import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.uikit.LocalUIViewController

/**
 * Captures [content] for OpenTelemetry Swift's `SessionReplay`: after Compose draws, walks the
 * layout tree, encodes its wireframes as ReplayCodec v1 and posts them to the native
 * `SessionReplayCompose` bridge, which draws them in place of the Compose view's Metal layer.
 * Wrap the root content of a `ComposeUIViewController` with it, and call the bridge's
 * `ComposeSessionReplay.install()` from Swift when replay starts.
 *
 * When [enabled] is false, [content] composes unchanged and nothing is walked. It is read once.
 */
@Composable
public fun SessionReplayCapture(enabled: Boolean = true, content: @Composable () -> Unit) {
    val capture = remember { if (enabled) ComposeSessionReplay.start() else null }
    if (capture == null) {
        content()
        return
    }
    val controller = LocalUIViewController.current
    val modifier = remember(capture, controller) {
        Modifier.sessionReplayRoot { root -> capture.attach(root, controller.view) }
    }
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val placeables = measurables.map { it.measure(constraints) }
        val width = if (constraints.hasBoundedWidth) constraints.maxWidth else placeables.maxOfOrNull { it.width } ?: 0
        val height = if (constraints.hasBoundedHeight) constraints.maxHeight else placeables.maxOfOrNull { it.height } ?: 0
        layout(width, height) { placeables.forEach { it.place(0, 0) } }
    }
}

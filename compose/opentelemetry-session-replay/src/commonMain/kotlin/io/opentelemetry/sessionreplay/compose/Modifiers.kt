// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

@file:Suppress("INVISIBLE_MEMBER", "INVISIBLE_REFERENCE")

package io.opentelemetry.sessionreplay.compose

import androidx.compose.ui.Modifier
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.requireLayoutNode
import androidx.compose.ui.platform.InspectorInfo

/**
 * Overrides replay privacy for this element and everything inside it, as
 * `UIView.sessionReplayPrivacy` does for UIKit views. The nearest override wins, and it may tighten
 * the host view's privacy but never loosen it.
 */
public fun Modifier.sessionReplayPrivacy(mode: ReplayPrivacyOverride): Modifier = this then ReplayPrivacyElement(mode)

internal data class ReplayPrivacyElement(val mode: ReplayPrivacyOverride) : ModifierNodeElement<ReplayPrivacyNode>() {
    override fun create(): ReplayPrivacyNode = ReplayPrivacyNode()

    override fun update(node: ReplayPrivacyNode) {}

    override fun InspectorInfo.inspectableProperties() {
        name = "sessionReplayPrivacy"
        properties["mode"] = mode
    }
}

internal class ReplayPrivacyNode : Modifier.Node()

/** Reports the root of the layout tree this element is attached to, and `null` once detached. */
public fun Modifier.sessionReplayRoot(onRoot: (ReplayRoot?) -> Unit): Modifier = this then ReplayRootElement(onRoot)

internal class ReplayRootElement(private val onRoot: (ReplayRoot?) -> Unit) : ModifierNodeElement<ReplayRootNode>() {
    override fun create(): ReplayRootNode = ReplayRootNode(onRoot)

    override fun update(node: ReplayRootNode) {
        node.onRoot = onRoot
    }

    override fun hashCode(): Int = onRoot.hashCode()

    override fun equals(other: Any?): Boolean = other is ReplayRootElement && other.onRoot === onRoot

    override fun InspectorInfo.inspectableProperties() {
        name = "sessionReplayRoot"
    }
}

internal class ReplayRootNode(var onRoot: (ReplayRoot?) -> Unit) : Modifier.Node() {
    override fun onAttach() {
        val root = requireLayoutNode().owner?.root ?: return
        onRoot(ReplayRoot(root))
    }

    override fun onDetach() {
        onRoot(null)
    }
}

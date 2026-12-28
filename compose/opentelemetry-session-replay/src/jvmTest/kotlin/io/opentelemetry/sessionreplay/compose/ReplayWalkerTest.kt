// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

package io.opentelemetry.sessionreplay.compose

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicSecureTextField
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.runtime.Composable
import androidx.compose.ui.ImageComposeScene
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.ColorPainter
import androidx.compose.ui.platform.isDebugInspectorInfoEnabled
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.use
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ReplayWalkerTest {
    private var inspectorWasEnabled = false

    @BeforeTest
    fun enableInspector() {
        inspectorWasEnabled = isDebugInspectorInfoEnabled
        isDebugInspectorInfoEnabled = true
    }

    @AfterTest
    fun restoreInspector() {
        isDebugInspectorInfoEnabled = inspectorWasEnabled
    }

    /** Composes [content] at 2 px per point in a 200 × 400 pt scene and walks it. */
    private fun walk(content: @Composable () -> Unit): List<ReplayWireframe> = walkTwice(content).first

    private fun walkTwice(content: @Composable () -> Unit): Pair<List<ReplayWireframe>, List<ReplayWireframe>> {
        var root: ReplayRoot? = null
        return ImageComposeScene(400, 800, Density(2f)) {
            Box(Modifier.sessionReplayRoot { root = it }) { content() }
        }.use { scene ->
            scene.render()
            val walker = ReplayWalker()
            val first = walker.walk(assertNotNull(root))
            scene.render()
            first to walker.walk(root!!)
        }
    }

    @Test
    fun drawsABackgroundWithItsShapeInPoints() {
        val wireframes = walk {
            Box(Modifier.padding(10.dp).size(100.dp, 50.dp).background(Color(0xFF336699), RoundedCornerShape(8.dp)))
        }

        val shape = wireframes.single()
        assertEquals(ReplayWireframeKind.Shape, shape.kind)
        assertEquals(Rect(10f, 10f, 110f, 60f), shape.frame)
        assertEquals(0x336699FF, shape.background)
        assertEquals(8f, shape.cornerRadius)
        assertNull(shape.clip)
    }

    @Test
    fun roundsABackgroundToTheShapeItsNodeIsClippedTo() {
        val wireframes = walk {
            Column {
                Box(Modifier.size(100.dp, 50.dp).clip(RoundedCornerShape(12.dp)).background(Color.Gray))
                Box(Modifier.size(100.dp, 50.dp).clip(RoundedCornerShape(12.dp)).padding(10.dp).background(Color.Gray))
            }
        }

        assertEquals(listOf(12f, 0f), wireframes.map { it.cornerRadius })
    }

    @Test
    fun drawsABorderAsAShapeOutline() {
        val wireframes = walk { Box(Modifier.size(40.dp).border(2.dp, Color.Red, RoundedCornerShape(4.dp))) }

        val border = wireframes.single()
        assertEquals(0xFF0000FF.toInt(), border.borderColor)
        assertEquals(2f, border.borderWidth)
        assertNull(border.background)
    }

    @Test
    fun drawsTextWithItsStyleAndColourProducer() {
        val wireframes = walk {
            BasicText(
                "Keynote",
                Modifier.padding(start = 20.dp, top = 30.dp),
                style = TextStyle(fontSize = 22.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center),
                color = { Color(0xFF112233) },
                maxLines = 2,
            )
        }

        val text = wireframes.single()
        assertEquals(ReplayWireframeKind.Text, text.kind)
        assertEquals(ReplayTextRole.Display, text.role)
        assertEquals(20f, text.frame.left)
        assertEquals(30f, text.frame.top)
        val style = assertNotNull(text.text)
        assertEquals("Keynote", style.value)
        assertEquals(22f, style.fontSize)
        assertEquals(0x112233FF, style.color)
        assertTrue(style.isBold)
        assertEquals(ReplayTextAlignment.Center, style.alignment)
        assertFalse(style.isTopAligned)
        assertEquals(1, style.maximumLines)
    }

    @Test
    fun reportsTheLinesTextWrapsToAsItsLineLimit() {
        val wireframes = walk {
            BasicText("Opening Keynote of the conference", Modifier.width(60.dp), style = TextStyle(fontSize = 16.sp), maxLines = 2)
        }

        assertEquals(2, assertNotNull(wireframes.single().text).maximumLines)
    }

    @Test
    fun marksTextFieldsAsInputAndPasswordFieldsAsSecure() {
        val wireframes = walk {
            Column {
                BasicTextField(rememberTextFieldState("kodee@example.com"), Modifier.size(150.dp, 30.dp))
                BasicSecureTextField(rememberTextFieldState("hunter2"), Modifier.size(150.dp, 30.dp))
            }
        }

        val texts = wireframes.filter { it.text != null }
        assertEquals(listOf(ReplayTextRole.Input, ReplayTextRole.Secure), texts.map { it.role })
        assertEquals("kodee@example.com", texts[0].text?.value)
    }

    @Test
    fun clipsChildrenToAClippingAncestor() {
        val wireframes = walk {
            Box(Modifier.size(50.dp).clipToBounds()) {
                Box(Modifier.offset(30.dp, 0.dp).size(40.dp).background(Color.Blue))
            }
        }

        val child = wireframes.single()
        assertEquals(Rect(30f, 0f, 70f, 40f), child.frame)
        assertEquals(Rect(30f, 0f, 50f, 40f), child.clip)
    }

    @Test
    fun multipliesLayerAlphaAndSkipsInvisibleLayers() {
        val wireframes = walk {
            Column {
                Box(Modifier.alpha(0.5f)) { Box(Modifier.size(10.dp).alpha(0.5f).background(Color.Green)) }
                Box(Modifier.graphicsLayer { alpha = 0f }.size(10.dp).background(Color.Red))
            }
        }

        assertEquals(listOf(0.25f), wireframes.map { it.opacity })
    }

    @Test
    fun hidesASubtreeBehindOnePlaceholder() {
        val wireframes = walk {
            Box(Modifier.size(80.dp).sessionReplayPrivacy(ReplayPrivacyOverride.Hide).background(Color.Red)) {
                BasicText("secret")
            }
        }

        val hidden = wireframes.single()
        assertEquals(ReplayWireframeKind.Placeholder, hidden.kind)
        assertEquals(ReplayPrivacyOverride.Hide, hidden.privacy)
    }

    @Test
    fun carriesAPrivacyOverrideToDescendants() {
        val wireframes = walk {
            Box(Modifier.sessionReplayPrivacy(ReplayPrivacyOverride.Mask)) { BasicText("Kodee") }
        }

        assertEquals(ReplayPrivacyOverride.Mask, wireframes.single().privacy)
    }

    @Test
    fun drawsPaintedImagesWithTheirTintAndPixels() {
        val wireframes = walk {
            Image(ColorPainter(Color.White), "Kodee", Modifier.size(24.dp), colorFilter = ColorFilter.tint(Color.Magenta))
        }

        val image = wireframes.single()
        assertEquals(ReplayWireframeKind.Image, image.kind)
        assertEquals(0xFF00FFFF.toInt(), image.background)
        val bitmap = assertNotNull(assertNotNull(image.image).render(96))
        val rgba = rgbaBytes(bitmap)
        assertEquals(listOf(255, 0, 255, 255), rgba.take(4).map { it.toInt() and 0xFF })
    }

    @Test
    fun drawsInPaintOrderWithStableUniqueKeys() {
        val (first, second) = walkTwice {
            Box(Modifier.size(100.dp).background(Color.Yellow)) {
                BasicText("A")
                BasicText("B", Modifier.offset(0.dp, 20.dp))
            }
        }

        assertEquals(listOf(null, "A", "B"), first.map { it.text?.value })
        assertEquals(first.map { it.key }, second.map { it.key })
        assertEquals(first.size, first.map { it.key }.toSet().size)
    }
}

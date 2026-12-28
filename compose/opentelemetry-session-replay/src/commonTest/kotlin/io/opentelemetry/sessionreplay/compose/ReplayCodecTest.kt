// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

package io.opentelemetry.sessionreplay.compose

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.ImageBitmap
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals

/** Reads the layout ReplayCodec documents, so a change to either side shows up here. */
private class Reader(val data: ByteArray) {
    var offset = 0
    fun u8(): Int = data[offset++].toInt() and 0xFF
    fun u16(): Int = u8() or (u8() shl 8)
    fun u32(): Long = (u16().toLong()) or (u16().toLong() shl 16)
    fun f32(): Float = Float.fromBits(u32().toInt())
    fun str(): String? {
        val length = u32()
        if (length == 0xFFFFFFFFL) return null
        val value = data.decodeToString(offset, offset + length.toInt())
        offset += length.toInt()
        return value
    }
}

private object FixedImage : ReplayImageSource {
    override val identity: Any = this
    override fun render(maximumDimension: Int): ImageBitmap? = null
}

/** The documented sample message, as the Swift bridge's tests decode it. */
internal val sampleWireframes = listOf(
    ReplayWireframe(key = 7, kind = ReplayWireframeKind.Shape, frame = Rect(1f, 2f, 4f, 6f), background = 0x11223344),
    ReplayWireframe(
        key = 0xFFFFFFFFL,
        kind = ReplayWireframeKind.Text,
        frame = Rect(0f, 0f, 100f, 20f),
        clip = Rect(0f, 0f, 50f, 20f),
        borderColor = 0xAABBCCDD.toInt(),
        borderWidth = 2f,
        opacity = 0.5f,
        role = ReplayTextRole.Secure,
        privacy = ReplayPrivacyOverride.Hide,
        label = "é",
        text = ReplayText(
            value = "Pétra", fontSize = 17f, color = 0x01020304, isBold = true,
            alignment = ReplayTextAlignment.Right, maximumLines = 3, family = ReplayFontFamily.Mono,
        ),
    ),
    ReplayWireframe(key = 9, kind = ReplayWireframeKind.Image, frame = Rect(0f, 0f, 10f, 10f), image = FixedImage),
)

internal const val SAMPLE_HEX =
    "01d204000005000000" + "2f686f6d65" + "03000000" +
        "07000000" + "00020000" + "0000803f" + "00000040" + "00004040" + "00008040" + "44332211" + "00000000" + "0000803f" +
        "ffffffff" + "011d0303" + "00000000" + "00000000" + "0000c842" + "0000a041" +
        "00000000" + "00000000" + "00004842" + "0000a041" + "ddccbbaa" + "00000040" + "00000000" + "0000003f" +
        "06000000" + "50c3a9747261" + "00008841" + "01" + "04030201" + "01" + "02" + "01" + "0300" + "02" +
        "02000000" + "c3a9" +
        "09000000" + "02200000" + "00000000" + "00000000" + "00002041" + "00002041" + "00000000" + "0000803f" +
        "2a000000"

internal fun hex(bytes: ByteArray): String = bytes.joinToString("") { (it.toInt() and 0xFF).toString(16).padStart(2, '0') }

class ReplayCodecTest {
    @Test
    fun encodesTheDocumentedLayoutWithOptionalFieldsByFlag() {
        val message = ReplayCodec.encode(sampleWireframes, walkMicros = 1234, screen = "/home", imageId = { 42 })

        val r = Reader(message)
        assertEquals(listOf<Any?>(1, 1234L, "/home", 3L), listOf(r.u8(), r.u32(), r.str(), r.u32()))
        assertEquals(listOf<Any>(7L, 0, 2, 0, 0), listOf(r.u32(), r.u8(), r.u8(), r.u8(), r.u8()))
        assertEquals(listOf(1f, 2f, 3f, 4f), listOf(r.f32(), r.f32(), r.f32(), r.f32()))
        assertEquals(0x11223344L, r.u32())
        assertEquals(listOf(0f, 1f), listOf(r.f32(), r.f32()))

        assertEquals(listOf<Any>(0xFFFFFFFFL, 1, 1 or 4 or 8 or 16, 3, 3), listOf(r.u32(), r.u8(), r.u8(), r.u8(), r.u8()))
        assertEquals(listOf(0f, 0f, 100f, 20f), listOf(r.f32(), r.f32(), r.f32(), r.f32()))
        assertEquals(listOf(0f, 0f, 50f, 20f), listOf(r.f32(), r.f32(), r.f32(), r.f32()))
        assertEquals(listOf<Any>(0xAABBCCDDL, 2f), listOf(r.u32(), r.f32()))
        assertEquals(listOf(0f, 0.5f), listOf(r.f32(), r.f32()))
        assertEquals(
            listOf<Any?>("Pétra", 17f, 1, 0x01020304L, 1, 2, 1, 3, 2),
            listOf(r.str(), r.f32(), r.u8(), r.u32(), r.u8(), r.u8(), r.u8(), r.u16(), r.u8()),
        )
        assertEquals("é", r.str())

        assertEquals(listOf<Any>(9L, 2, 32), listOf(r.u32(), r.u8(), r.u8()))
        r.offset += 2 + 16 + 8
        assertEquals(42L, r.u32())
        assertEquals(message.size, r.offset)
    }

    @Test
    fun matchesTheSampleBytesTheSwiftDecoderReads() {
        val message = ReplayCodec.encode(sampleWireframes, walkMicros = 1234, screen = "/home", imageId = { 42 })

        assertEquals(SAMPLE_HEX, hex(message))
    }

    @Test
    fun omitsImageReferencesWithoutAnImageIdentifier() {
        val message = ReplayCodec.encode(sampleWireframes.subList(2, 3), walkMicros = 0)

        val r = Reader(message)
        r.offset = 1 + 4 + 4 + 4 + 4 + 1
        assertEquals(0, r.u8())
        assertEquals(message.size, r.offset + 2 + 16 + 8)
    }

    @Test
    fun stampsWalkMicrosAfterEncoding() {
        val message = ReplayCodec.encode(emptyList(), walkMicros = 0)

        ReplayCodec.setWalkMicros(message, 0x01020304)

        assertContentEquals(byteArrayOf(1, 4, 3, 2, 1), message.copyOf(5))
    }

    @Test
    fun encodesAnImageMessage() {
        val message = ReplayCodec.encodeImage(5, 1, 2, ByteArray(8) { it.toByte() })

        assertEquals("05000000" + "0100" + "0200" + "0001020304050607", hex(message))
    }
}

// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

package io.opentelemetry.sessionreplay.compose

/**
 * Encodes a capture as ReplayCodec v1, byte for byte the layout of the Flutter plugin's
 * `lib/src/codec.dart`, which the native decoder reads. Little-endian:
 *
 * ```text
 * capture   := u8 version=1, u32 walkMicros, str? screen, u32 count, wireframe*
 * wireframe := u32 key, u8 kind (s t i p), u8 flags, u8 role, u8 privacy (0 none, else override + 1),
 *              f32 x y w h, [f32 x y w h clip], [u32 background], [u32 border, f32 width],
 *              f32 cornerRadius, f32 opacity, [text], [str label], [u32 image]
 * flags     := 1 clip, 2 background, 4 border, 8 text, 16 label, 32 image
 * text      := str value, f32 fontSize, u8 hasColor, [u32 color], u8 bold, u8 align (l c r),
 *              u8 topAligned, u16 maxLines, u8 family (sans serif mono rounded)
 * str       := u32 byteLength (0xFFFFFFFF for none), utf8
 * ```
 *
 * Colours are 0xRRGGBBAA. An image message is u32 identifier, u16 width, u16 height, then
 * unpremultiplied RGBA.
 */
public object ReplayCodec {
    public const val VERSION: Int = 1

    /** The byte offset of `walkMicros`, so a caller can stamp the walk's duration after encoding. */
    public const val WALK_MICROS_OFFSET: Int = 1

    public fun encode(
        wireframes: List<ReplayWireframe>,
        walkMicros: Long,
        screen: String? = null,
        imageId: ((ReplayImageSource) -> Long?)? = null,
    ): ByteArray {
        val out = ByteWriter(64 + wireframes.size * 48)
        out.u8(VERSION)
        out.u32(walkMicros.coerceIn(0, 0xFFFFFFFFL))
        out.string(screen)
        out.u32(wireframes.size.toLong())
        for (w in wireframes) {
            val image = w.image
            val imageRef = if (image == null || imageId == null) null else imageId(image)
            val flags = (if (imageRef != null) 32 else 0) or (if (w.clip != null) 1 else 0) or
                (if (w.background != null) 2 else 0) or (if (w.borderColor != null) 4 else 0) or
                (if (w.text != null) 8 else 0) or (if (w.label != null) 16 else 0)
            out.u32(w.key and 0xFFFFFFFFL)
            out.u8(w.kind.ordinal)
            out.u8(flags)
            out.u8(w.role.ordinal)
            out.u8(w.privacy?.let { it.ordinal + 1 } ?: 0)
            out.rect(w.frame.left, w.frame.top, w.frame.width, w.frame.height)
            w.clip?.let { out.rect(it.left, it.top, it.width, it.height) }
            w.background?.let { out.u32(it.toLong() and 0xFFFFFFFFL) }
            w.borderColor?.let {
                out.u32(it.toLong() and 0xFFFFFFFFL)
                out.f32(w.borderWidth)
            }
            out.f32(w.cornerRadius)
            out.f32(w.opacity)
            w.text?.let { text ->
                out.string(text.value)
                out.f32(text.fontSize)
                out.u8(if (text.color != null) 1 else 0)
                text.color?.let { out.u32(it.toLong() and 0xFFFFFFFFL) }
                out.u8(if (text.isBold) 1 else 0)
                out.u8(text.alignment.ordinal)
                out.u8(if (text.isTopAligned) 1 else 0)
                out.u16(text.maximumLines.coerceIn(0, 0xFFFF))
                out.u8(text.family.ordinal)
            }
            w.label?.let { out.string(it) }
            imageRef?.let { out.u32(it) }
        }
        return out.toByteArray()
    }

    /** Stamps `walkMicros` into an encoded capture. */
    public fun setWalkMicros(message: ByteArray, walkMicros: Long) {
        val value = walkMicros.coerceIn(0, 0xFFFFFFFFL)
        for (i in 0 until 4) message[WALK_MICROS_OFFSET + i] = (value shr (8 * i)).toByte()
    }

    /** Encodes an image message from unpremultiplied RGBA bytes. */
    public fun encodeImage(id: Long, width: Int, height: Int, rgba: ByteArray): ByteArray {
        require(width in 1..0xFFFF && height in 1..0xFFFF && rgba.size == width * height * 4)
        val out = ByteWriter(8 + rgba.size)
        out.u32(id and 0xFFFFFFFFL)
        out.u16(width)
        out.u16(height)
        out.bytes(rgba)
        return out.toByteArray()
    }
}

internal class ByteWriter(capacity: Int) {
    private var buffer = ByteArray(maxOf(capacity, 16))
    private var size = 0

    private fun ensure(extra: Int) {
        if (size + extra <= buffer.size) return
        var next = buffer.size * 2
        while (next < size + extra) next *= 2
        buffer = buffer.copyOf(next)
    }

    fun u8(value: Int) {
        ensure(1)
        buffer[size++] = value.toByte()
    }

    fun u16(value: Int) {
        ensure(2)
        buffer[size++] = value.toByte()
        buffer[size++] = (value shr 8).toByte()
    }

    fun u32(value: Long) {
        ensure(4)
        for (i in 0 until 4) buffer[size++] = (value shr (8 * i)).toByte()
    }

    fun f32(value: Float) {
        u32(value.toRawBits().toLong() and 0xFFFFFFFFL)
    }

    fun rect(x: Float, y: Float, width: Float, height: Float) {
        f32(x)
        f32(y)
        f32(width)
        f32(height)
    }

    fun string(value: String?) {
        if (value == null) {
            u32(0xFFFFFFFFL)
            return
        }
        val bytes = value.encodeToByteArray()
        u32(bytes.size.toLong())
        bytes(bytes)
    }

    fun bytes(bytes: ByteArray) {
        ensure(bytes.size)
        bytes.copyInto(buffer, size)
        size += bytes.size
    }

    fun toByteArray(): ByteArray = buffer.copyOf(size)
}

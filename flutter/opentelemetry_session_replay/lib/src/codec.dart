// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'wireframe.dart';

/// Encodes a capture for the native plugin, little-endian:
///
/// ```text
/// capture   := u8 version=1, u32 walkMicros, str? screen, u32 count, wireframe*
/// wireframe := u32 key, u8 kind (s t i p), u8 flags, u8 role, u8 privacy (0 none, else override + 1),
///              f32 x y w h, [f32 x y w h clip], [u32 background], [u32 border, f32 width],
///              f32 cornerRadius, f32 opacity, [text], [str label], [u32 image]
/// flags     := 1 clip, 2 background, 4 border, 8 text, 16 label, 32 image
/// text      := str value, f32 fontSize, u8 hasColor, [u32 color], u8 bold, u8 align (l c r),
///              u8 topAligned, u16 maxLines, u8 family (sans serif mono rounded)
/// str       := u32 byteLength (0xFFFFFFFF for none), utf8
/// ```
///
/// Colours are 0xRRGGBBAA. An image identifier names an image sent on the images channel as
/// u32 identifier, u16 width, u16 height, then unpremultiplied RGBA.
class ReplayCodec {
  static const int version = 1;

  static ByteData encode(List<ReplayWireframe> wireframes,
      {required int walkMicros, String? screen, int? Function(ui.Image image)? imageId}) {
    final WriteBuffer buffer = WriteBuffer(startCapacity: 64 + wireframes.length * 48);
    buffer.putUint8(version);
    buffer.putUint32(walkMicros.clamp(0, 0xFFFFFFFF), endian: Endian.little);
    _string(buffer, screen);
    buffer.putUint32(wireframes.length, endian: Endian.little);
    for (final ReplayWireframe w in wireframes) {
      final ui.Image? image = w.image;
      final int? imageRef = image == null || imageId == null ? null : imageId(image);
      final int flags = (imageRef != null ? 32 : 0) | (w.clip != null ? 1 : 0) |
          (w.background != null ? 2 : 0) |
          (w.borderColor != null ? 4 : 0) |
          (w.text != null ? 8 : 0) |
          (w.label != null ? 16 : 0);
      buffer.putUint32(w.key, endian: Endian.little);
      buffer.putUint8(w.kind.index);
      buffer.putUint8(flags);
      buffer.putUint8(w.role.index);
      buffer.putUint8(w.privacy == null ? 0 : w.privacy! + 1);
      _rect(buffer, w.frame.left, w.frame.top, w.frame.width, w.frame.height);
      final clip = w.clip;
      if (clip != null) _rect(buffer, clip.left, clip.top, clip.width, clip.height);
      if (w.background != null) buffer.putUint32(w.background!, endian: Endian.little);
      if (w.borderColor != null) {
        buffer.putUint32(w.borderColor!, endian: Endian.little);
        _float(buffer, w.borderWidth);
      }
      _float(buffer, w.cornerRadius);
      _float(buffer, w.opacity);
      final ReplayText? text = w.text;
      if (text != null) {
        _string(buffer, text.value);
        _float(buffer, text.fontSize);
        buffer.putUint8(text.color != null ? 1 : 0);
        if (text.color != null) buffer.putUint32(text.color!, endian: Endian.little);
        buffer.putUint8(text.isBold ? 1 : 0);
        buffer.putUint8(text.alignment.index);
        buffer.putUint8(text.isTopAligned ? 1 : 0);
        buffer.putUint16(text.maximumLines.clamp(0, 0xFFFF), endian: Endian.little);
        buffer.putUint8(text.family.index);
      }
      if (w.label != null) _string(buffer, w.label);
      if (imageRef != null) buffer.putUint32(imageRef, endian: Endian.little);
    }
    return buffer.done();
  }

  static void _rect(WriteBuffer buffer, double x, double y, double width, double height) {
    _float(buffer, x);
    _float(buffer, y);
    _float(buffer, width);
    _float(buffer, height);
  }

  static final ByteData _scratch = ByteData(4);

  static void _float(WriteBuffer buffer, double value) {
    _scratch.setFloat32(0, value, Endian.little);
    buffer.putUint32(_scratch.getUint32(0, Endian.little), endian: Endian.little);
  }

  static void _string(WriteBuffer buffer, String? value) {
    if (value == null) {
      buffer.putUint32(0xFFFFFFFF, endian: Endian.little);
      return;
    }
    final Uint8List bytes = utf8.encode(value);
    buffer.putUint32(bytes.length, endian: Endian.little);
    buffer.putUint8List(bytes);
  }
}

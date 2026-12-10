// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opentelemetry_session_replay/opentelemetry_session_replay.dart';
import 'package:opentelemetry_session_replay/src/codec.dart';

/// Reads the layout ReplayCodec documents, so a change to either side shows up here.
class _Reader {
  _Reader(this.data);
  final ByteData data;
  int offset = 0;
  int u8() => data.getUint8(offset++);
  int u16() => data.getUint16((offset += 2) - 2, Endian.little);
  int u32() => data.getUint32((offset += 4) - 4, Endian.little);
  double f32() => data.getFloat32((offset += 4) - 4, Endian.little);
  String? str() {
    final int length = u32();
    if (length == 0xFFFFFFFF) return null;
    final String value = utf8.decode(data.buffer.asUint8List(data.offsetInBytes + offset, length));
    offset += length;
    return value;
  }
}

void main() {
  test('encodes the documented layout, optional fields by flag', () async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawPaint(ui.Paint());
    final ui.Image image = recorder.endRecording().toImageSync(2, 2);
    final ByteData message = ReplayCodec.encode(
      <ReplayWireframe>[
        const ReplayWireframe(key: 7, kind: ReplayWireframeKind.shape, frame: Rect.fromLTWH(1, 2, 3, 4), background: 0x11223344),
        const ReplayWireframe(
          key: 0xFFFFFFFF,
          kind: ReplayWireframeKind.text,
          frame: Rect.fromLTWH(0, 0, 100, 20),
          clip: Rect.fromLTWH(0, 0, 50, 20),
          borderColor: 0xAABBCCDD,
          borderWidth: 2,
          opacity: 0.5,
          role: ReplayTextRole.secure,
          privacy: 2,
          label: 'é',
          text: ReplayText(value: 'Pétra', fontSize: 17, color: 0x01020304, isBold: true,
              alignment: ReplayTextAlignment.right, maximumLines: 3, family: ReplayFontFamily.mono),
        ),
        ReplayWireframe(key: 9, kind: ReplayWireframeKind.image, frame: const Rect.fromLTWH(0, 0, 10, 10), image: image),
      ],
      walkMicros: 1234,
      screen: '/home',
      imageId: (_) => 42,
    );

    final _Reader r = _Reader(message);
    expect(<Object?>[r.u8(), r.u32(), r.str(), r.u32()], <Object?>[1, 1234, '/home', 3]);
    expect(<int>[r.u32(), r.u8(), r.u8(), r.u8(), r.u8()], <int>[7, 0, 2, 0, 0]);
    expect(<double>[r.f32(), r.f32(), r.f32(), r.f32()], <double>[1, 2, 3, 4]);
    expect(r.u32(), 0x11223344);
    expect(<double>[r.f32(), r.f32()], <double>[0, 1]);

    expect(<int>[r.u32(), r.u8(), r.u8(), r.u8(), r.u8()], <int>[0xFFFFFFFF, 1, 1 | 4 | 8 | 16, 3, 3]);
    expect(<double>[r.f32(), r.f32(), r.f32(), r.f32()], <double>[0, 0, 100, 20]);
    expect(<double>[r.f32(), r.f32(), r.f32(), r.f32()], <double>[0, 0, 50, 20]);
    expect(<Object>[r.u32(), r.f32()], <Object>[0xAABBCCDD, 2]);
    expect(<double>[r.f32(), r.f32()], <double>[0, 0.5]);
    expect(<Object?>[r.str(), r.f32(), r.u8(), r.u32(), r.u8(), r.u8(), r.u8(), r.u16(), r.u8()],
        <Object?>['Pétra', 17, 1, 0x01020304, 1, 2, 1, 3, 2]);
    expect(r.str(), 'é');

    expect(<int>[r.u32(), r.u8(), r.u8()], <int>[9, 2, 32]);
    r.offset += 2 + 16 + 8;
    expect(r.u32(), 42);
    expect(r.offset, message.lengthInBytes);
  });
}

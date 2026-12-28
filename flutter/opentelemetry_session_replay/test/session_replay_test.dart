// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/services.dart';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opentelemetry_session_replay/opentelemetry_session_replay.dart';

void main() {
  testWidgets('walks after drawn frames, no sooner than the minimum interval, and slows when nothing records',
      (WidgetTester tester) async {
    final List<ByteData> messages = <ByteData>[];
    int reply = 1;
    tester.binding.defaultBinaryMessenger.setMockMessageHandler('io.opentelemetry.sessionreplay/frames',
        (ByteData? message) async {
      messages.add(message!);
      return ByteData(1)..setUint8(0, reply);
    });
    final ValueNotifier<int> counter = ValueNotifier<int>(0);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: ValueListenableBuilder<int>(valueListenable: counter, builder: (_, int value, _) => Text('n $value')),
    ));

    final SessionReplay replay = SessionReplay.start();
    await tester.pump(const Duration(milliseconds: 1));
    expect(messages, hasLength(1), reason: 'the first walk follows the first frame');
    expect(messages.single.getUint8(0), 1);
    expect(messages.single.getUint32(5 + 4, Endian.little), greaterThan(0), reason: 'wireframe count');

    counter.value = 1;
    await tester.pump();
    expect(messages, hasLength(1), reason: 'a frame within the minimum interval waits');
    await tester.pump(const Duration(milliseconds: 300));
    expect(messages, hasLength(2));

    await tester.pump(const Duration(seconds: 3));
    expect(messages, hasLength(2), reason: 'no frame, no walk');

    reply = 0;
    counter.value = 2;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(messages, hasLength(3));
    counter.value = 3;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(messages, hasLength(3), reason: 'unobserved content walks once per idle interval');
    await tester.pump(const Duration(seconds: 2));
    expect(messages, hasLength(4));
    expect(replay.stats.walks, 4);
    replay.stop();
  });
}

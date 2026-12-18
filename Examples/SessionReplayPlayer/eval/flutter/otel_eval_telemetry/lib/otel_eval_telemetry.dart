import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:opentelemetry_session_replay/opentelemetry_session_replay.dart';

/// Replay-eval hooks: starts Flutter capture unless SESSION_REPLAY or SESSION_REPLAY_FLUTTER is
/// off, and reports frame build and raster times every 5 s over the `otel.eval` channel, which
/// OtelEvalTelemetryPlugin emits as `eval.flutter.frames` log records.
class ReplayEval {
  static const MethodChannel _channel = MethodChannel('otel.eval');
  static final List<int> _build = <int>[];
  static final List<int> _raster = <int>[];
  static final List<int> _total = <int>[];
  static DateTime _windowStart = DateTime.now();

  static Future<void> start() async {
    SchedulerBinding.instance.addTimingsCallback(_timings);
    final String? replay = await _channel.invokeMethod<String>('setting', 'SESSION_REPLAY');
    final String? flutter = await _channel.invokeMethod<String>('setting', 'SESSION_REPLAY_FLUTTER');
    if (replay != 'off' && flutter != 'off') SessionReplay.start();
  }

  static void _timings(List<FrameTiming> timings) {
    for (final FrameTiming t in timings) {
      _build.add(t.buildDuration.inMicroseconds);
      _raster.add(t.rasterDuration.inMicroseconds);
      _total.add(t.totalSpan.inMicroseconds);
    }
    final DateTime now = DateTime.now();
    if (now.difference(_windowStart) < const Duration(seconds: 5)) return;
    final ReplayWalkStats? stats = SessionReplay.instance?.stats;
    _channel.invokeMethod<void>('frames', <String, Object>{
      'start_ms': _windowStart.millisecondsSinceEpoch,
      'end_ms': now.millisecondsSinceEpoch,
      'frames': _build.length,
      'build_us': _summary(_build),
      'raster_us': _summary(_raster),
      'total_us': _summary(_total),
      'walks': stats?.walks ?? 0,
      'walk_us': stats?.micros ?? 0,
      'walk_slowest_us': stats?.slowestMicros ?? 0,
      'wireframes': stats?.lastWireframes ?? 0,
    });
    _build.clear();
    _raster.clear();
    _total.clear();
    _windowStart = now;
  }

  /// [sum, p50, p90, max, count over 16.7 ms].
  static List<int> _summary(List<int> values) {
    if (values.isEmpty) return <int>[0, 0, 0, 0, 0];
    final List<int> sorted = List<int>.of(values)..sort();
    int at(double q) => sorted[math.min(sorted.length - 1, (q * sorted.length).floor())];
    return <int>[
      sorted.fold<int>(0, (int a, int b) => a + b),
      at(0.5),
      at(0.9),
      sorted.last,
      sorted.where((int v) => v > 16667).length,
    ];
  }
}

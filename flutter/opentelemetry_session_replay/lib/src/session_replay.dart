// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:developer' show Timeline;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'codec.dart';
import 'walker.dart';

/// Captures the Flutter UI as wireframes for OpenTelemetry Swift's `SessionReplay`, which
/// draws them in place of the Flutter view's placeholder and masks, diffs, encodes and exports
/// them as it does UIKit views.
///
/// Walks follow the native scheduler's rules: only after Flutter drew a frame, no sooner than
/// [minimumInterval] after the last walk, and within [mainThreadBudget] of UI-isolate time,
/// which on iOS is the main thread. A walk runs after a frame, or between frames, never during
/// one. While no native replay draws the content, walks slow to one per [idleInterval].
class SessionReplay {
  SessionReplay._(this.minimumInterval, this.maximumInterval, this.mainThreadBudget);

  static SessionReplay? _instance;

  /// The running instance, if [start] was called.
  static SessionReplay? get instance => _instance;

  final Duration minimumInterval;
  final Duration maximumInterval;
  final double mainThreadBudget;
  static const Duration idleInterval = Duration(seconds: 2);
  static const double _burstSeconds = 0.1;

  static const BasicMessageChannel<ByteData> _channel =
      BasicMessageChannel<ByteData>('io.opentelemetry.sessionreplay/frames', BinaryCodec());
  static const BasicMessageChannel<ByteData> _imageChannel =
      BasicMessageChannel<ByteData>('io.opentelemetry.sessionreplay/images', BinaryCodec());

  /// The longest edge of a read-back image, as \`SessionReplayConfig.maximumImageDimension\`.
  static const int maximumImageDimension = 96;

  /// The most images one walk starts reading back.
  static const int _imagesPerWalk = 4;

  final ReplayWalker _walker = ReplayWalker();
  final Stopwatch _clock = Stopwatch()..start();
  Timer? _timer;
  bool _running = false;
  bool _changed = true;
  bool _walkPending = false;
  bool _sending = false;
  bool _observed = true;
  bool _capturesImages = false;
  final Expando<int> _imageIds = Expando<int>('SessionReplay.images');
  int _nextImageId = 0;
  int _imagesThisWalk = 0;
  bool _listening = false;
  double _lastWalk = double.negativeInfinity;
  double _earliestWalk = 0;
  double _credit = _burstSeconds;
  double _creditTime = 0;

  /// Starts capturing, once; later calls return the running instance. Call it after \`runApp\`,
  /// or after the app's own binding is initialized: it never installs a binding itself, so apps
  /// with a custom binding keep theirs.
  static SessionReplay start({
    Duration minimumInterval = const Duration(milliseconds: 250),
    Duration maximumInterval = const Duration(milliseconds: 800),
    double mainThreadBudget = 0.02,
  }) {
    final SessionReplay replay = _instance ??= SessionReplay._(minimumInterval, maximumInterval, mainThreadBudget);
    replay._resume();
    return replay;
  }

  /// Stops capturing. The native side keeps drawing the last content until replay stops there.
  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
    _walkPending = false;
  }

  bool get isRunning => _running;

  /// Walks so far, with their UI-isolate time, encoding included, and the last walk's size.
  ReplayWalkStats get stats => _stats;
  ReplayWalkStats _stats = const ReplayWalkStats();

  void _resume() {
    if (_running) return;
    _running = true;
    _changed = true;
    if (!_listening) {
      _listening = true;
      SchedulerBinding.instance.addPersistentFrameCallback(_frameDrawn);
    }
    _schedule();
  }

  double get _now => _clock.elapsedMicroseconds / 1e6;

  double _seconds(Duration duration) => duration.inMicroseconds / 1e6;

  void _frameDrawn(Duration _) {
    if (!_running) return;
    _changed = true;
    _schedule();
  }

  void _schedule() {
    if (!_running || _walkPending || _sending || !_changed) return;
    _walkPending = true;
    final double interval = _seconds(_observed ? minimumInterval : idleInterval);
    final double delay = math.max(_lastWalk + interval, _earliestWalk) - _now;
    final SchedulerBinding binding = SchedulerBinding.instance;
    if (delay <= 0 && binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => _walk(), debugLabel: 'SessionReplay.walk');
    } else {
      _timer = Timer(Duration(microseconds: math.max(0, (delay * 1e6).round())), _walkBetweenFrames);
    }
  }

  void _walkBetweenFrames() {
    _timer = null;
    final SchedulerBinding binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.idle && !binding.hasScheduledFrame) {
      _walk();
    } else {
      binding.addPostFrameCallback((_) => _walk(), debugLabel: 'SessionReplay.walk');
    }
  }

  void _walk() {
    _walkPending = false;
    if (!_running || !_changed || _sending) return;
    final Element? root = WidgetsBinding.instance.rootElement;
    final RenderView? view = _implicitView();
    if (root == null || view == null) return;
    _changed = false;
    final double start = _now;
    int count = 0;
    _imagesThisWalk = 0;
    final ByteData message = Timeline.timeSync('SessionReplay walk', () {
      final wireframes = _walker.walk(root, view);
      count = wireframes.length;
      return ReplayCodec.encode(wireframes, walkMicros: 0, imageId: _capturesImages ? _imageId : null);
    });
    final double duration = _now - start;
    final int micros = (duration * 1e6).round();
    message.setUint32(1, micros, Endian.little);
    _stats = ReplayWalkStats(
      walks: _stats.walks + 1,
      micros: _stats.micros + micros,
      slowestMicros: math.max(_stats.slowestMicros, micros),
      lastWireframes: count,
    );
    _spend(start, duration);
    _sending = true;
    _channel.send(message).then(_replied, onError: (Object _) => _replied(null));
  }

  void _replied(ByteData? reply) {
    _sending = false;
    final int status = reply != null && reply.lengthInBytes > 0 ? reply.getUint8(0) : 0;
    _observed = status & 1 != 0;
    _capturesImages = status & 2 != 0;
    _schedule();
  }

  /// The identifier of [image], downscaling it and starting its read-back the first time, at most
  /// [_imagesPerWalk] per walk. Its pixels reach the native side after this walk's message, so the
  /// next walk draws it.
  int? _imageId(ui.Image image) {
    final int? known = _imageIds[image];
    if (known != null) return known;
    if (_imagesThisWalk >= _imagesPerWalk) return null;
    _imagesThisWalk += 1;
    final int id = _imageIds[image] = _nextImageId = (_nextImageId + 1) & 0x7FFFFFFF;
    final double scale = math.min(1, maximumImageDimension / math.max(image.width, image.height));
    final int width = math.max(1, (image.width * scale).round());
    final int height = math.max(1, (image.height * scale).round());
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    Canvas(recorder).drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final ui.Picture picture = recorder.endRecording();
    final ui.Image small = picture.toImageSync(width, height);
    picture.dispose();
    _sendImage(id, small);
    return id;
  }

  Future<void> _sendImage(int id, ui.Image image) async {
    try {
      final ByteData? rgba = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (rgba == null) return;
      final WriteBuffer buffer = WriteBuffer(startCapacity: 8 + rgba.lengthInBytes)
        ..putUint32(id, endian: Endian.little)
        ..putUint16(image.width, endian: Endian.little)
        ..putUint16(image.height, endian: Endian.little)
        ..putUint8List(rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes));
      await _imageChannel.send(buffer.done());
    } finally {
      image.dispose();
    }
  }

  /// The budget is a bucket, as in the native scheduler: it fills at [mainThreadBudget] seconds
  /// per second up to 100 ms, each walk drains its duration, and its debt is capped at one
  /// [maximumInterval] of budget.
  void _spend(double start, double duration) {
    final double budget = mainThreadBudget;
    _credit = math.max(-_seconds(maximumInterval) * budget,
        math.min(_burstSeconds, _credit + (start - _creditTime) * budget) - duration);
    _creditTime = start;
    _lastWalk = start;
    _earliestWalk = start + math.max(0, -_credit) / budget;
  }

  static RenderView? _implicitView() {
    final Iterable<RenderView> views = RendererBinding.instance.renderViews;
    final implicit = WidgetsBinding.instance.platformDispatcher.implicitView;
    for (final RenderView view in views) {
      if (view.flutterView == implicit) return view;
    }
    return views.isEmpty ? null : views.first;
  }
}

/// What [SessionReplay]'s walks cost so far.
class ReplayWalkStats {
  const ReplayWalkStats({this.walks = 0, this.micros = 0, this.slowestMicros = 0, this.lastWireframes = 0});

  final int walks;

  /// UI-isolate time of all walks, encoding included, in microseconds.
  final int micros;
  final int slowestMicros;
  final int lastWireframes;
}

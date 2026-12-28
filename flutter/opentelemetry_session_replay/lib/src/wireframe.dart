// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui' show Image, Rect;

/// What a wireframe draws, as `Wireframe.Kind` in OpenTelemetry Swift.
enum ReplayWireframeKind { shape, text, image, placeholder }

/// What kind of text a wireframe carries, which decides how native masking treats it.
enum ReplayTextRole { none, display, input, secure }

enum ReplayTextAlignment { left, center, right }

/// The generic family of a font; only the generic family leaves the app, never a font name.
enum ReplayFontFamily { sansSerif, serif, mono, rounded }

class ReplayText {
  const ReplayText({
    required this.value,
    required this.fontSize,
    this.color,
    this.isBold = false,
    this.alignment = ReplayTextAlignment.left,
    this.isTopAligned = true,
    this.maximumLines = 0,
    this.family = ReplayFontFamily.sansSerif,
  });

  final String value;
  final double fontSize;

  /// 0xRRGGBBAA.
  final int? color;
  final bool isBold;
  final ReplayTextAlignment alignment;
  final bool isTopAligned;

  /// The most lines the text wraps to; 0 means no limit.
  final int maximumLines;
  final ReplayFontFamily family;
}

/// One drawable box, in logical pixels of the Flutter view, which are iOS points.
class ReplayWireframe {
  const ReplayWireframe({
    required this.key,
    required this.kind,
    required this.frame,
    this.clip,
    this.background,
    this.borderColor,
    this.borderWidth = 0,
    this.cornerRadius = 0,
    this.opacity = 1,
    this.text,
    this.role = ReplayTextRole.none,
    this.privacy,
    this.label,
    this.image,
  });

  /// Unique in a capture, below 2³², and stable while its element stays mounted.
  final int key;
  final ReplayWireframeKind kind;
  final Rect frame;

  /// The visible part of [frame] when ancestors clip it.
  final Rect? clip;

  /// 0xRRGGBBAA.
  final int? background;
  final int? borderColor;
  final double borderWidth;
  final double cornerRadius;
  final double opacity;
  final ReplayText? text;
  final ReplayTextRole role;

  /// The nearest enclosing [ReplayPrivacy] override's index in `ReplayPrivacyOverride`, or null.
  final int? privacy;
  final String? label;

  /// The image an image wireframe draws, read back only when the native side sends image content.
  final Image? image;
}

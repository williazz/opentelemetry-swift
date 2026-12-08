// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'privacy.dart';
import 'wireframe.dart';

/// Walks the element tree in paint order and turns what each render object draws into
/// wireframes in the view's logical pixels.
///
/// Geometry, clips, opacity and visibility come from the render tree: each render object's
/// paint transform, approximate paint clip and opacity compose with its render parent's, and a
/// child its parent does not paint, such as an offstage route or a hidden [IndexedStack] child,
/// hides its subtree. Widgets supply what render objects keep private, such as [ColoredBox]'s
/// colour, [Icon]s and [ReplayPrivacy] overrides.
class ReplayWalker {
  ReplayWalker({this.maximumWireframes = 3000});

  /// The most wireframes one walk keeps, bottom first; the native side keeps the topmost 1500.
  final int maximumWireframes;

  final Expando<int> _serials = Expando<int>('ReplayWalker');
  int _nextSerial = 0;
  final Map<RenderObject, _Paint> _paints = HashMap<RenderObject, _Paint>.identity();
  final Map<RenderObject, Set<RenderObject>> _onstage = HashMap<RenderObject, Set<RenderObject>>.identity();
  final List<ReplayWireframe> _wireframes = <ReplayWireframe>[];
  RenderView? _view;

  static final _Paint _hidden = _Paint(Matrix4.zero(), Rect.zero, 0, false);

  /// Walks [root]'s subtree as drawn into [view]. Call it when no frame is being built, such as
  /// in a post-frame callback, so layout and paint are current.
  List<ReplayWireframe> walk(Element root, RenderView view) {
    _view = view;
    _wireframes.clear();
    try {
      _visit(root, const _Scope());
      return List<ReplayWireframe>.of(_wireframes);
    } finally {
      _paints.clear();
      _onstage.clear();
      _wireframes.clear();
      _view = null;
    }
  }

  void _visit(Element element, _Scope scope) {
    if (_wireframes.length >= maximumWireframes) return;
    final Widget widget = element.widget;
    if (widget is ReplayPrivacy) {
      if (widget.mode == ReplayPrivacyOverride.hide) {
        _hide(element, scope);
        return;
      }
      scope = scope.copyWith(privacy: widget.mode.index);
    } else if (widget is EditableText) {
      final ReplayTextRole role = _isSensitive(widget) ? ReplayTextRole.secure : ReplayTextRole.input;
      if (role.index > scope.minimumRole.index) scope = scope.copyWith(minimumRole: role);
    } else if (widget is Icon) {
      scope = scope.copyWith(inIcon: true);
    }
    if (element is RenderObjectElement) {
      final RenderObject render = element.renderObject;
      final _Paint paint = _paint(render);
      if (!paint.visible) return;
      if (render is RenderBox && render.hasSize) _draw(element, widget, render, paint, scope);
    }
    element.visitChildren((Element child) => _visit(child, scope));
  }

  // Paint state

  _Paint _paint(RenderObject render) {
    final _Paint? cached = _paints[render];
    if (cached != null) return cached;
    final RenderObject? parent = render.parent;
    final _Paint result;
    if (parent == null) {
      final RenderView? view = _view;
      result = identical(render, view) ? _Paint(Matrix4.identity(), Offset.zero & view!.size, 1, true) : _hidden;
    } else {
      final _Paint outer = _paint(parent);
      if (!outer.visible || !parent.paintsChild(render) || !_isOnstage(parent, render)) {
        result = _hidden;
      } else if (parent is RenderView) {
        result = outer;
      } else {
        final Matrix4 transform = outer.transform.clone();
        parent.applyPaintTransform(render, transform);
        Rect clip = outer.clip;
        final Rect? childClip = parent.describeApproximatePaintClip(render);
        if (childClip != null) clip = clip.intersect(MatrixUtils.transformRect(outer.transform, childClip));
        final double opacity = outer.opacity * _opacityOf(parent);
        result = _Paint(transform, clip, opacity, opacity > 0.004 && clip.width > 0 && clip.height > 0);
      }
    }
    _paints[render] = result;
    return result;
  }

  /// Whether [parent] paints [child], for parents with several children that skip some, such as
  /// an overlay's offstage routes: the children a parent visits for semantics are those it paints.
  bool _isOnstage(RenderObject parent, RenderObject child) {
    if (parent is! ContainerRenderObjectMixin) return true;
    final Set<RenderObject> onstage = _onstage.putIfAbsent(parent, () {
      final Set<RenderObject> children = HashSet<RenderObject>.identity();
      parent.visitChildrenForSemantics(children.add);
      return children;
    });
    return onstage.contains(child);
  }

  static double _opacityOf(RenderObject render) {
    if (render is RenderOpacity) return render.opacity;
    if (render is RenderAnimatedOpacityMixin) return render.opacity.value;
    if (render is RenderSliverOpacity) return render.opacity;
    return 1;
  }

  // Drawing

  void _draw(Element element, Widget widget, RenderBox render, _Paint paint, _Scope scope) {
    final Rect frame = MatrixUtils.transformRect(paint.transform, Offset.zero & render.size);
    if (frame.width <= 0 || frame.height <= 0 || !paint.clip.overlaps(frame)) return;
    final double scale = paint.transform.getMaxScaleOnAxis();
    if (widget is ColoredBox) {
      _shape(element, frame, paint, scope, background: _rgba(widget.color));
    } else if (render is RenderDecoratedBox) {
      _decoration(element, render.decoration, frame, scale, paint, scope);
    } else if (render is RenderPhysicalModel) {
      final double radius = render.shape == BoxShape.circle
          ? frame.shortestSide / 2
          : (render.borderRadius?.topLeft.x ?? 0) * scale;
      _shape(element, frame, paint, scope, background: _rgba(render.color), cornerRadius: radius);
    } else if (render is RenderPhysicalShape) {
      final CustomClipper<Path>? clipper = render.clipper;
      final double radius = clipper is ShapeBorderClipper ? _shapeRadius(clipper.shape, frame, scale) : 0;
      _shape(element, frame, paint, scope, background: _rgba(render.color), cornerRadius: radius);
    } else if (render is RenderParagraph) {
      _paragraph(element, render, frame, scale, paint, scope);
    } else if (render is RenderEditable) {
      _editable(element, render, frame, scale, paint, scope);
    } else if (render is RenderImage) {
      if (render.image == null) return;
      final double opacity = render.opacity?.value ?? 1;
      _emit(element, 2, ReplayWireframeKind.image, frame, paint, scope,
          opacity: opacity, label: render.fit == BoxFit.cover ? 'fill' : 'fit', image: render.image);
    }
  }

  void _decoration(Element element, Decoration decoration, Rect frame, double scale, _Paint paint, _Scope scope) {
    if (decoration is BoxDecoration) {
      int? borderColor;
      double borderWidth = 0;
      final BoxBorder? border = decoration.border;
      if (border is Border && border.isUniform && border.top.style != BorderStyle.none && border.top.width > 0) {
        borderColor = _rgba(border.top.color);
        borderWidth = border.top.width * scale;
      }
      final double radius = decoration.shape == BoxShape.circle
          ? frame.shortestSide / 2
          : (decoration.borderRadius?.resolve(TextDirection.ltr).topLeft.x ?? 0) * scale;
      _shape(element, frame, paint, scope,
          background: decoration.color != null ? _rgba(decoration.color!) : _gradient(decoration.gradient),
          borderColor: borderColor, borderWidth: borderWidth, cornerRadius: radius);
      final DecorationImage? image = decoration.image;
      if (image != null) {
        _emit(element, 2, ReplayWireframeKind.image, frame, paint, scope,
            cornerRadius: radius, opacity: image.opacity, label: image.fit == BoxFit.cover ? 'fill' : 'fit');
      }
    } else if (decoration is ShapeDecoration) {
      final ShapeBorder shape = decoration.shape;
      int? borderColor;
      double borderWidth = 0;
      if (shape is OutlinedBorder && shape.side.style != BorderStyle.none && shape.side.width > 0) {
        borderColor = _rgba(shape.side.color);
        borderWidth = shape.side.width * scale;
      }
      _shape(element, frame, paint, scope,
          background: decoration.color != null ? _rgba(decoration.color!) : _gradient(decoration.gradient),
          borderColor: borderColor, borderWidth: borderWidth, cornerRadius: _shapeRadius(shape, frame, scale));
    }
  }

  void _paragraph(Element element, RenderParagraph render, Rect frame, double scale, _Paint paint, _Scope scope) {
    final InlineSpan span = render.text;
    final String value = span.toPlainText(includeSemanticsLabels: false, includePlaceholders: false);
    if (value.trim().isEmpty) return;
    final TextStyle? style = _styleOf(span);
    final int? color = _textColor(style);
    if (scope.inIcon) {
      _emit(element, 2, ReplayWireframeKind.image, frame, paint, scope, background: color, label: 'icon');
      return;
    }
    final ReplayTextRole role = scope.minimumRole.index > ReplayTextRole.display.index ? scope.minimumRole : ReplayTextRole.display;
    _emit(element, 1, ReplayWireframeKind.text, frame, paint, scope,
        role: role,
        text: ReplayText(
          value: value,
          fontSize: render.textScaler.scale(style?.fontSize ?? 14) * scale,
          color: color,
          isBold: (style?.fontWeight?.value ?? 400) >= 600,
          alignment: _alignment(render.textAlign, render.textDirection),
          maximumLines: render.maxLines ?? 0,
          family: _family(style?.fontFamily),
        ));
  }

  void _editable(Element element, RenderEditable render, Rect frame, double scale, _Paint paint, _Scope scope) {
    final InlineSpan? span = render.text;
    final String value = span?.toPlainText(includeSemanticsLabels: false, includePlaceholders: false) ?? '';
    if (value.isEmpty) return;
    final TextStyle? style = span == null ? null : _styleOf(span);
    final ReplayTextRole role = render.obscureText || scope.minimumRole == ReplayTextRole.secure
        ? ReplayTextRole.secure
        : ReplayTextRole.input;
    _emit(element, 1, ReplayWireframeKind.text, frame, paint, scope,
        role: role,
        text: ReplayText(
          value: value,
          fontSize: render.textScaler.scale(style?.fontSize ?? 14) * scale,
          color: _textColor(style),
          isBold: (style?.fontWeight?.value ?? 400) >= 600,
          alignment: _alignment(render.textAlign, render.textDirection),
          maximumLines: render.maxLines ?? 0,
          family: _family(style?.fontFamily),
        ));
  }

  void _hide(Element element, _Scope scope) {
    final RenderObject? render = element.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return;
    final _Paint paint = _paint(render);
    if (!paint.visible) return;
    final Rect frame = MatrixUtils.transformRect(paint.transform, Offset.zero & render.size);
    if (frame.width <= 0 || frame.height <= 0 || !paint.clip.overlaps(frame)) return;
    _emit(element, 3, ReplayWireframeKind.placeholder, frame, paint, scope,
        background: 0xE6E6E6FF, label: 'hidden', privacy: ReplayPrivacyOverride.hide.index);
  }

  void _shape(Element element, Rect frame, _Paint paint, _Scope scope,
      {int? background, int? borderColor, double borderWidth = 0, double cornerRadius = 0}) {
    final bool fills = background != null && (background & 0xFF) > 2;
    final bool borders = borderColor != null && (borderColor & 0xFF) > 2 && borderWidth > 0;
    if (!fills && !borders) return;
    _emit(element, 0, ReplayWireframeKind.shape, frame, paint, scope,
        background: fills ? background : null,
        borderColor: borders ? borderColor : null,
        borderWidth: borders ? borderWidth : 0,
        cornerRadius: cornerRadius);
  }

  void _emit(Element element, int slot, ReplayWireframeKind kind, Rect frame, _Paint paint, _Scope scope,
      {int? background,
      int? borderColor,
      double borderWidth = 0,
      double cornerRadius = 0,
      double opacity = 1,
      ReplayText? text,
      ReplayTextRole role = ReplayTextRole.none,
      int? privacy,
      String? label,
      ui.Image? image}) {
    if (_wireframes.length >= maximumWireframes) return;
    final Rect clip = paint.clip;
    final bool clipped = clip.left > frame.left || clip.top > frame.top || clip.right < frame.right || clip.bottom < frame.bottom;
    _wireframes.add(ReplayWireframe(
      key: (_serial(element) << 2 | slot) & 0xFFFFFFFF,
      kind: kind,
      frame: frame,
      clip: clipped ? clip : null,
      background: background,
      borderColor: borderColor,
      borderWidth: borderWidth,
      cornerRadius: cornerRadius,
      opacity: paint.opacity * opacity,
      text: text,
      role: role,
      privacy: privacy ?? scope.privacy,
      label: label,
      image: image,
    ));
  }

  int _serial(Element element) => _serials[element] ??= _nextSerial = (_nextSerial + 1) & 0x3FFFFFFF;

  // Conversions

  static bool _isSensitive(EditableText widget) {
    if (widget.obscureText) return true;
    const Set<String> sensitive = <String>{
      AutofillHints.password,
      AutofillHints.newPassword,
      AutofillHints.oneTimeCode,
      AutofillHints.creditCardNumber,
      AutofillHints.creditCardSecurityCode,
      AutofillHints.creditCardExpirationDate,
      AutofillHints.creditCardExpirationMonth,
      AutofillHints.creditCardExpirationYear,
      AutofillHints.creditCardExpirationDay,
      AutofillHints.creditCardName,
      AutofillHints.creditCardGivenName,
      AutofillHints.creditCardMiddleName,
      AutofillHints.creditCardFamilyName,
      AutofillHints.creditCardType,
    };
    return widget.autofillHints?.any(sensitive.contains) ?? false;
  }

  static TextStyle? _styleOf(InlineSpan span) {
    if (span.style != null) return span.style;
    if (span is TextSpan) {
      for (final InlineSpan child in span.children ?? const <InlineSpan>[]) {
        final TextStyle? style = _styleOf(child);
        if (style != null) return style;
      }
    }
    return null;
  }

  static int? _textColor(TextStyle? style) {
    final Color? color = style?.color ?? style?.foreground?.color;
    return color == null ? null : _rgba(color);
  }

  static ReplayTextAlignment _alignment(TextAlign align, TextDirection direction) {
    final bool rtl = direction == TextDirection.rtl;
    return switch (align) {
      TextAlign.center => ReplayTextAlignment.center,
      TextAlign.right => ReplayTextAlignment.right,
      TextAlign.start => rtl ? ReplayTextAlignment.right : ReplayTextAlignment.left,
      TextAlign.end => rtl ? ReplayTextAlignment.left : ReplayTextAlignment.right,
      TextAlign.left || TextAlign.justify => ReplayTextAlignment.left,
    };
  }

  static ReplayFontFamily _family(String? name) {
    if (name == null) return ReplayFontFamily.sansSerif;
    final String lower = name.toLowerCase();
    if (lower.contains('mono') || lower.contains('courier') || lower.contains('code')) return ReplayFontFamily.mono;
    if (lower.contains('rounded')) return ReplayFontFamily.rounded;
    if (lower.contains('serif') && !lower.contains('sans')) return ReplayFontFamily.serif;
    return ReplayFontFamily.sansSerif;
  }

  static double _shapeRadius(ShapeBorder shape, Rect frame, double scale) {
    if (shape is StadiumBorder || shape is CircleBorder) return frame.shortestSide / 2;
    if (shape is RoundedRectangleBorder) return shape.borderRadius.resolve(TextDirection.ltr).topLeft.x * scale;
    if (shape is ContinuousRectangleBorder) return shape.borderRadius.resolve(TextDirection.ltr).topLeft.x * scale / 2;
    if (shape is RoundedSuperellipseBorder) return shape.borderRadius.resolve(TextDirection.ltr).topLeft.x * scale;
    return 0;
  }

  static int? _gradient(Gradient? gradient) {
    if (gradient == null || gradient.colors.isEmpty) return null;
    double r = 0, g = 0, b = 0, a = 0;
    for (final Color color in gradient.colors) {
      r += color.r;
      g += color.g;
      b += color.b;
      a += color.a;
    }
    final int n = gradient.colors.length;
    return _rgba(Color.from(alpha: a / n, red: r / n, green: g / n, blue: b / n));
  }

  /// 0xRRGGBBAA.
  static int _rgba(Color color) {
    final int argb = color.toARGB32();
    return ((argb & 0xFFFFFF) << 8) | (argb >>> 24);
  }
}

class _Paint {
  _Paint(this.transform, this.clip, this.opacity, this.visible);

  final Matrix4 transform;
  final Rect clip;
  final double opacity;
  final bool visible;
}

class _Scope {
  const _Scope({this.privacy, this.minimumRole = ReplayTextRole.none, this.inIcon = false});

  final int? privacy;
  final ReplayTextRole minimumRole;
  final bool inIcon;

  _Scope copyWith({int? privacy, ReplayTextRole? minimumRole, bool? inIcon}) => _Scope(
        privacy: privacy ?? this.privacy,
        minimumRole: minimumRole ?? this.minimumRole,
        inIcon: inIcon ?? this.inIcon,
      );
}

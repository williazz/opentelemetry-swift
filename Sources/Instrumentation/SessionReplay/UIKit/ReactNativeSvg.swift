/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  import UIKit

  /// Reads the shapes react-native-svg draws, without linking it.
  ///
  /// `RNSVGSvgView` draws its whole tree of `RNSVGNode` subviews into its own backing store, so no
  /// layer holds the shapes. Each renderable node keeps the path it last drew (`path`, in its own
  /// space) and the transform it drew it with (`ctm`, from its space into the canvas's points), and
  /// its brushes give the colours. A node inherits each paint attribute missing from its `propList`
  /// from its groups, as react-native-svg merges them only while drawing; `currentColor` resolves
  /// to the nearest `color`. Groups add their opacity. A `TSpan`'s string is sent as one text line
  /// over the box its glyphs drew, in its fill and the nearest `fontSize`. Images, `use` references,
  /// gradients, patterns, clips and masks are not read.
  @MainActor
  final class ReactNativeSvg {
    struct Shape {
      /// The node that draws the shape, which keeps its wireframe id.
      let node: UIView
      /// Where the shape draws, in the canvas's bounds.
      let frame: CGRect
      let content: Content
      let opacity: Double
    }

    enum Content {
      case path(ReplayPath)
      case text(ReplayText)
    }

    private let canvasClass: AnyClass? = NSClassFromString("RNSVGSvgView")
    private static let groupClasses: Set<String> = ["RNSVGGroup", "RNSVGText", "RNSVGTextPath", "RNSVGTSpan"]
    private static let shapeClasses: Set<String> = ["RNSVGPath", "RNSVGRect", "RNSVGCircle", "RNSVGEllipse", "RNSVGLine"]
    private static let pathSelector = NSSelectorFromString("path")
    private static let colorSelector = NSSelectorFromString("getColorWithOpacity:")
    private static let lengthSelector = NSSelectorFromString("relativeOnOther:")
    private static let paintKeys = ["fill", "fillOpacity", "fillRule", "stroke", "strokeOpacity", "strokeWidth"]

    /// Paint attributes a node takes from its groups: a value per key, `NSNull` for an unset brush.
    private typealias Inherited = [String: Any]

    private struct Cached {
      let path: CGPath
      let ctm: CGAffineTransform
      let fill: ReplayColor?
      let stroke: ReplayColor?
      let lineWidth: CGFloat
      let evenOdd: Bool
      let shape: (frame: CGRect, path: ReplayPath)?
    }

    /// The nodes read in the last capture and in this one; a node no canvas drew in a capture is dropped.
    private var previous: [ObjectIdentifier: Cached] = [:]
    private var current: [ObjectIdentifier: Cached] = [:]

    func beginCapture() {
      previous = current
      current = [:]
    }

    func isCanvas(_ view: UIView) -> Bool {
      guard let canvasClass else { return false }
      return view.isKind(of: canvasClass)
    }

    /// The shapes a canvas draws, in paint order, with dynamic colours resolved for the canvas's traits
    /// as react-native-svg resolves them while drawing.
    func shapes(in canvas: UIView) -> [Shape] {
      var shapes: [Shape] = []
      canvas.traitCollection.performAsCurrent {
        collect(canvas.subviews, opacity: 1, inherited: [:], currentColor: Self.value(canvas, "color") as? UIColor,
              fontSize: nil, into: &shapes)
      }
      return shapes
    }

    private func collect(_ nodes: [UIView], opacity: Double, inherited: Inherited, currentColor: UIColor?,
                         fontSize: Double?, into shapes: inout [Shape]) {
      for node in nodes {
        let name = NSStringFromClass(type(of: node))
        let isGroup = Self.groupClasses.contains(name)
        guard isGroup || Self.shapeClasses.contains(name) else { continue }
        if (Self.value(node, "display") as? String) == "none" { continue }
        let nodeOpacity = opacity * Self.number(node, "opacity")
        guard nodeOpacity > 0.01 else { continue }
        let paint = Self.paint(of: node, inherited: inherited)
        let color = (Self.value(node, "color") as? UIColor) ?? currentColor
        if isGroup {
          let nodeFontSize = Self.fontSize(of: node) ?? fontSize
          if let content = Self.value(node, "content") as? String, !content.isEmpty {
            if let text = Self.text(content, of: node, paint: paint, currentColor: color, fontSize: nodeFontSize) {
              shapes.append(Shape(node: node, frame: text.frame, content: .text(text.text), opacity: nodeOpacity))
            }
            continue
          }
          collect(node.subviews, opacity: nodeOpacity, inherited: paint, currentColor: color, fontSize: nodeFontSize,
                  into: &shapes)
          continue
        }
        let key = ObjectIdentifier(node)
        guard let entry = read(node, paint: paint, currentColor: color, cached: current[key] ?? previous[key]) else { continue }
        current[key] = entry
        if let shape = entry.shape {
          shapes.append(Shape(node: node, frame: shape.frame, content: .path(shape.path), opacity: nodeOpacity))
        }
      }
    }

    private func read(_ node: UIView, paint: Inherited, currentColor: UIColor?, cached: Cached?) -> Cached? {
      guard let path = Self.path(of: node), !path.isEmpty,
            let ctm = (Self.value(node, "ctm") as? NSValue)?.cgAffineTransformValue else { return nil }
      func attribute(_ key: String) -> Any? {
        guard let value = paint[key] else { return Self.value(node, key) }
        return value is NSNull ? nil : value
      }
      func number(_ key: String) -> Double { (attribute(key) as? NSNumber)?.doubleValue ?? 1 }
      let fill = Self.color(of: attribute("fill"), opacity: number("fillOpacity"), currentColor: currentColor)
      var stroke = Self.color(of: attribute("stroke"), opacity: number("strokeOpacity"), currentColor: currentColor)
      let width = stroke == nil ? 0 : Self.length(node, attribute("strokeWidth"))
      if width <= 0 { stroke = nil }
      let evenOdd = (attribute("fillRule") as? NSNumber)?.int32Value == 0
      if let cached, cached.path === path || cached.path == path, cached.ctm == ctm, cached.fill == fill,
         cached.stroke == stroke, cached.lineWidth == width, cached.evenOdd == evenOdd {
        return cached
      }
      return Cached(path: path, ctm: ctm, fill: fill, stroke: stroke, lineWidth: width, evenOdd: evenOdd,
                    shape: Self.shape(path, ctm: ctm, fill: fill, stroke: stroke, lineWidth: width, evenOdd: evenOdd))
    }

    private static func shape(_ path: CGPath, ctm: CGAffineTransform, fill: ReplayColor?, stroke: ReplayColor?,
                              lineWidth: CGFloat, evenOdd: Bool) -> (frame: CGRect, path: ReplayPath)? {
      guard fill != nil || stroke != nil else { return nil }
      var transform = ctm
      guard let drawn = path.copy(using: &transform) else { return nil }
      let scale = sqrt(abs(ctm.a * ctm.d - ctm.b * ctm.c))
      let width = lineWidth * scale
      let inset = -(stroke == nil ? 0 : width / 2)
      let box = drawn.boundingBoxOfPath.insetBy(dx: inset, dy: inset)
      guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite,
            let d = UIKitCaptureSource.svgPath(drawn, origin: box.origin, scaleX: 1, scaleY: 1) else { return nil }
      return (box, ReplayPath(d: d, fill: fill, stroke: stroke, lineWidth: Double(width), evenOdd: evenOdd))
    }

    /// A text span's string as one line over the box its glyph outlines cover in the canvas. The line's
    /// height is the font's, centred on that box, and its width is the glyphs'.
    private static func text(_ content: String, of node: UIView, paint: Inherited, currentColor: UIColor?,
                             fontSize: Double?) -> (frame: CGRect, text: ReplayText)? {
      guard let path = path(of: node), !path.isEmpty,
            let ctm = (value(node, "ctm") as? NSValue)?.cgAffineTransformValue else { return nil }
      var transform = ctm
      guard let drawn = path.copy(using: &transform) else { return nil }
      let box = drawn.boundingBoxOfPath
      guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite else { return nil }
      let scale = sqrt(abs(ctm.a * ctm.d - ctm.b * ctm.c))
      let size = fontSize.map { $0 * Double(scale) } ?? Double(box.height) / 0.72
      let fillValue = paint["fill"].map { $0 is NSNull ? nil : $0 } ?? value(node, "fill")
      let opacity = (paint["fillOpacity"] as? NSNumber ?? value(node, "fillOpacity") as? NSNumber)?.doubleValue ?? 1
      let color = Self.color(of: fillValue, opacity: opacity, currentColor: currentColor)
      let height = CGFloat(size) * 1.2
      let frame = CGRect(x: box.minX, y: box.midY - height / 2, width: box.width, height: height)
      return (frame, ReplayText(value: content, color: color, fontSize: size, fitsFrameWidth: true))
    }

    /// The `fontSize` a node's `font` sets, in its own units.
    private static func fontSize(of node: UIView) -> Double? {
      guard let font = value(node, "font") as? [String: Any], let size = font["fontSize"] else { return nil }
      if let number = size as? NSNumber { return number.doubleValue }
      if let string = size as? String, let number = Double(string.trimmingCharacters(in: .letters)) { return number }
      return nil
    }

    private static func path(of node: UIView) -> CGPath? {
      guard node.responds(to: pathSelector) else { return nil }
      typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<CGPath>?
      let getter = unsafeBitCast(node.method(for: pathSelector), to: Getter.self)
      return getter(node, pathSelector)?.takeUnretainedValue()
    }

    /// The paint attributes a node sets or inherits: its own for keys in its `propList`, its groups'
    /// for the rest. A key in neither keeps the node's own value.
    private static func paint(of node: UIView, inherited: Inherited) -> Inherited {
      let own = Set((value(node, "propList") as? [String]) ?? [])
      var paint = inherited
      for key in paintKeys where own.contains(key) {
        paint[key] = value(node, key) ?? NSNull()
      }
      return paint
    }

    private static func color(of brush: Any?, opacity: Double, currentColor: UIColor?) -> ReplayColor? {
      guard let brush = brush as? NSObject else { return nil }
      if NSStringFromClass(type(of: brush)) == "RNSVGBrush" {
        guard let currentColor else { return nil }
        let color = currentColor.cgColor
        return UIKitCaptureSource.color(color.copy(alpha: color.alpha * CGFloat(opacity)) ?? color).flatMap { $0.isVisible ? $0 : nil }
      }
      guard brush.responds(to: colorSelector) else { return nil }
      typealias Getter = @convention(c) (AnyObject, Selector, CGFloat) -> Unmanaged<CGColor>?
      let getter = unsafeBitCast(brush.method(for: colorSelector), to: Getter.self)
      guard let color = getter(brush, colorSelector, CGFloat(opacity))?.takeRetainedValue() else { return nil }
      return UIKitCaptureSource.color(color).flatMap { $0.isVisible ? $0 : nil }
    }

    private static func length(_ node: UIView, _ length: Any?) -> CGFloat {
      guard let length = length as? NSObject, node.responds(to: lengthSelector) else { return 0 }
      typealias Getter = @convention(c) (AnyObject, Selector, AnyObject) -> CGFloat
      let getter = unsafeBitCast(node.method(for: lengthSelector), to: Getter.self)
      return getter(node, lengthSelector, length)
    }

    private static func number(_ node: UIView, _ key: String) -> Double {
      (value(node, key) as? NSNumber)?.doubleValue ?? 1
    }

    /// A property read by key-value coding, or `nil` where this react-native-svg has no such getter.
    private static func value(_ node: NSObject, _ key: String) -> Any? {
      node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil
    }
  }
#endif

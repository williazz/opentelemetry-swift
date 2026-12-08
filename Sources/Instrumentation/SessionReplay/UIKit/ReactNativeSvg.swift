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
  /// its brushes give the colours. Groups add their opacity. Text, images, `use` references,
  /// gradients, patterns, clips and masks are not read.
  @MainActor
  final class ReactNativeSvg {
    struct Shape {
      /// The node that draws the shape, which keeps its wireframe id.
      let node: UIView
      /// Where the shape draws, in the canvas's bounds.
      let frame: CGRect
      let path: ReplayPath
      let opacity: Double
    }

    private let canvasClass: AnyClass? = NSClassFromString("RNSVGSvgView")
    private static let groupClasses: Set<String> = ["RNSVGGroup"]
    private static let shapeClasses: Set<String> = ["RNSVGPath", "RNSVGRect", "RNSVGCircle", "RNSVGEllipse", "RNSVGLine"]
    private static let pathSelector = NSSelectorFromString("path")
    private static let colorSelector = NSSelectorFromString("getColorWithOpacity:")
    private static let lengthSelector = NSSelectorFromString("relativeOnOther:")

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

    /// The shapes a canvas draws, in paint order.
    func shapes(in canvas: UIView) -> [Shape] {
      var shapes: [Shape] = []
      collect(canvas.subviews, opacity: 1, into: &shapes)
      return shapes
    }

    private func collect(_ nodes: [UIView], opacity: Double, into shapes: inout [Shape]) {
      for node in nodes {
        let name = NSStringFromClass(type(of: node))
        let isGroup = Self.groupClasses.contains(name)
        guard isGroup || Self.shapeClasses.contains(name) else { continue }
        if (Self.value(node, "display") as? String) == "none" { continue }
        let nodeOpacity = opacity * Self.number(node, "opacity")
        guard nodeOpacity > 0.01 else { continue }
        if isGroup {
          collect(node.subviews, opacity: nodeOpacity, into: &shapes)
          continue
        }
        let key = ObjectIdentifier(node)
        guard let entry = read(node, cached: current[key] ?? previous[key]) else { continue }
        current[key] = entry
        if let shape = entry.shape {
          shapes.append(Shape(node: node, frame: shape.frame, path: shape.path, opacity: nodeOpacity))
        }
      }
    }

    private func read(_ node: UIView, cached: Cached?) -> Cached? {
      guard let path = Self.path(of: node), !path.isEmpty,
            let ctm = (Self.value(node, "ctm") as? NSValue)?.cgAffineTransformValue else { return nil }
      let fill = Self.color(of: Self.value(node, "fill"), opacity: Self.number(node, "fillOpacity"))
      var stroke = Self.color(of: Self.value(node, "stroke"), opacity: Self.number(node, "strokeOpacity"))
      let width = stroke == nil ? 0 : Self.length(node, Self.value(node, "strokeWidth"))
      if width <= 0 { stroke = nil }
      let evenOdd = (Self.value(node, "fillRule") as? NSNumber)?.int32Value == 0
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

    private static func path(of node: UIView) -> CGPath? {
      guard node.responds(to: pathSelector) else { return nil }
      typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<CGPath>?
      let getter = unsafeBitCast(node.method(for: pathSelector), to: Getter.self)
      return getter(node, pathSelector)?.takeUnretainedValue()
    }

    private static func color(of brush: Any?, opacity: Double) -> ReplayColor? {
      guard let brush = brush as? NSObject, brush.responds(to: colorSelector) else { return nil }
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

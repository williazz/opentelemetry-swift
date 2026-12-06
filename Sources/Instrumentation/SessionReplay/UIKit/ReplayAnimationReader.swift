/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import QuartzCore
  import UIKit

  /// Turns the Core Animation animations running on a layer into `ReplayAnimation`s a player can
  /// evaluate. Key paths replay can't draw, such as rotation and paths, are skipped.
  @MainActor
  enum ReplayAnimationReader {
    /// Reads every animation on `layer`, with begin times converted from media time to dates.
    /// `anchor` is the layer's centre in screen points, which scale animations scale about.
    static func animations(on layer: CALayer, anchor: CGPoint, mediaNow: CFTimeInterval = CACurrentMediaTime(),
                           now: Date = Date()) -> [ReplayAnimation] {
      guard let keys = layer.animationKeys(), !keys.isEmpty else { return [] }
      var result: [ReplayAnimation] = []
      for key in keys {
        guard let animation = layer.animation(forKey: key) else { continue }
        let begin = animation.beginTime > 0 ? animation.beginTime : mediaNow
        read(animation, begin: begin, layer: layer, anchor: anchor, mediaNow: mediaNow, now: now, into: &result)
      }
      return result
    }

    private static func read(_ animation: CAAnimation, begin: CFTimeInterval, layer: CALayer, anchor: CGPoint,
                             mediaNow: CFTimeInterval, now: Date, into result: inout [ReplayAnimation]) {
      let speed = animation.speed == 0 ? 1 : Double(animation.speed)
      if let group = animation as? CAAnimationGroup {
        for child in group.animations ?? [] {
          read(child, begin: begin + child.beginTime / speed, layer: layer, anchor: anchor, mediaNow: mediaNow, now: now, into: &result)
        }
        return
      }
      guard let property = animation as? CAPropertyAnimation, let keyPath = property.keyPath,
            begin.isFinite, animation.duration.isFinite else { return }
      let beginDate = now.addingTimeInterval(begin - mediaNow)
      let timing = animation.timingFunction.map(controlPoints)
      for (path, extract) in extractors(for: keyPath) {
        var replay: ReplayAnimation
        if let spring = animation as? CASpringAnimation {
          replay = ReplayAnimation(keyPath: path, begin: beginDate, duration: Double(spring.settlingDuration) / speed,
                                   spring: [Double(spring.mass), Double(spring.stiffness), Double(spring.damping),
                                            Double(spring.initialVelocity)])
        } else {
          replay = ReplayAnimation(keyPath: path, begin: beginDate, duration: animation.duration / speed, timing: timing)
        }
        if let basic = animation as? CABasicAnimation {
          let current = currentValue(of: keyPath, on: layer.presentation() ?? layer)
          let model = currentValue(of: keyPath, on: layer)
          guard let from = (basic.fromValue ?? current).flatMap(extract),
                let to = (basic.toValue ?? model).flatMap(extract) else { continue }
          if from == to { continue }
          replay.from = from
          replay.to = to
        } else if let keyframes = animation as? CAKeyframeAnimation {
          let values = (keyframes.values ?? []).compactMap(extract)
          guard values.count >= 2, values.count == keyframes.values?.count else { continue }
          replay.keyframes = values
          replay.keyTimes = keyframes.keyTimes?.map(\.doubleValue)
          replay.timing = keyframes.timingFunctions?.first.map(controlPoints)
        } else {
          continue
        }
        replay.repeatCount = Double(animation.repeatCount)
        replay.autoreverses = animation.autoreverses
        if path == .scale { replay.anchor = [Double(anchor.x), Double(anchor.y)] }
        result.append(replay)
      }
    }

    /// The replay key paths a Core Animation key path maps to, each with how to read its values.
    static func extractors(for keyPath: String) -> [(ReplayAnimation.KeyPath, (Any) -> [Double]?)] {
      switch keyPath {
      case "position": [(.position, { point($0).map { [$0.x, $0.y] } })]
      case "position.x": [(.position, { number($0).map { [$0, 0] } })]
      case "position.y": [(.position, { number($0).map { [0, $0] } })]
      case "opacity": [(.opacity, { number($0).map { [$0] } })]
      case "bounds": [(.size, { ($0 as? NSValue).map { [Double($0.cgRectValue.width), Double($0.cgRectValue.height)] } })]
      case "bounds.size": [(.size, { ($0 as? NSValue).map { [Double($0.cgSizeValue.width), Double($0.cgSizeValue.height)] } })]
      case "transform":
        [(.translation, { affine($0).map { [$0.tx, $0.ty] } }), (.scale, { affine($0).map { [$0.sx, $0.sy] } })]
      case "transform.translation": [(.translation, { ($0 as? NSValue).map { [Double($0.cgSizeValue.width), Double($0.cgSizeValue.height)] } })]
      case "transform.translation.x": [(.translation, { number($0).map { [$0, 0] } })]
      case "transform.translation.y": [(.translation, { number($0).map { [0, $0] } })]
      case "transform.scale": [(.scale, { number($0).map { [$0, $0] } })]
      case "transform.scale.x": [(.scale, { number($0).map { [$0, 1] } })]
      case "transform.scale.y": [(.scale, { number($0).map { [1, $0] } })]
      case "backgroundColor": [(.backgroundColor, { color($0) })]
      case "cornerRadius": [(.cornerRadius, { number($0).map { [$0] } })]
      default: []
      }
    }

    private static func currentValue(of keyPath: String, on layer: CALayer) -> Any? {
      layer.value(forKeyPath: keyPath)
    }

    private static func number(_ value: Any) -> Double? {
      (value as? NSNumber)?.doubleValue
    }

    private static func point(_ value: Any) -> (x: Double, y: Double)? {
      guard let point = (value as? NSValue)?.cgPointValue else { return nil }
      return (Double(point.x), Double(point.y))
    }

    /// A transform's translation and scale, when it is a 2D scale and translation only.
    private static func affine(_ value: Any) -> (tx: Double, ty: Double, sx: Double, sy: Double)? {
      guard let transform = (value as? NSValue)?.caTransform3DValue, CATransform3DIsAffine(transform) else { return nil }
      let affine = CATransform3DGetAffineTransform(transform)
      guard abs(affine.b) < 1e-6, abs(affine.c) < 1e-6 else { return nil }
      return (Double(affine.tx), Double(affine.ty), Double(affine.a), Double(affine.d))
    }

    private static func color(_ value: Any) -> [Double]? {
      guard CFGetTypeID(value as CFTypeRef) == CGColor.typeID else { return nil }
      let cgColor = value as! CGColor
      guard let color = UIKitCaptureSource.color(cgColor) else { return nil }
      return [Double(color.red), Double(color.green), Double(color.blue), Double(color.alpha)]
    }

    private static func controlPoints(_ function: CAMediaTimingFunction) -> [Double] {
      var c1: [Float] = [0, 0]
      var c2: [Float] = [0, 0]
      function.getControlPoint(at: 1, values: &c1)
      function.getControlPoint(at: 2, values: &c2)
      return [Double(c1[0]), Double(c1[1]), Double(c2[0]), Double(c2[1])]
    }
  }
#endif

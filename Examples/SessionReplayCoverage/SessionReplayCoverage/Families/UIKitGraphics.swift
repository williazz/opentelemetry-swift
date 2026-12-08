/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

enum UIKitGraphicsFamily: CoverageFamily {
  static let name = "UIKitGraphics"

  @MainActor static var screens: [CoverageScreen] {
    [viewScreen, drawScreen, layerScreen, layer3DScreen, shapeScreen, gradientScreen, replicatorScreen, textLayerScreen,
     blurScreen, vibrancyScreen, glassScreen, cornerScreen, edgeScreen, animationScreen]
  }
}

/// A view with its layer configured by `configure`, for single-layer samples.
@MainActor
func layerBox(_ color: UIColor = .systemBlue, _ configure: (CALayer) -> Void = { _ in }) -> UIView {
  let view = UIView()
  view.backgroundColor = color
  configure(view.layer)
  return view
}

/// A sublayer inset in a host view, for CALayer-only drawing.
@MainActor
func sublayerBox(inset: CGFloat = 12, _ configure: @escaping (CALayer) -> Void) -> UIView {
  let sub = CALayer()
  configure(sub)
  return KitLayerHostView([sub]) { host in
    sub.bounds = CGRect(origin: .zero, size: host.bounds.insetBy(dx: inset, dy: inset).size)
    sub.position = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
  }
}

/// A custom control: five stars whose look follows `isEnabled`, `isHighlighted` and `isSelected`.
final class StarRatingControl: UIControl {
  private let stars = (0 ..< 5).map { _ in UIImageView(image: UIImage(systemName: "star.fill")) }
  var rating = 3 { didSet { refresh() } }

  override init(frame: CGRect) {
    super.init(frame: frame)
    stars.forEach(addSubview)
    layer.cornerRadius = 10
    refresh()
  }

  required init?(coder: NSCoder) { fatalError() }

  override var isEnabled: Bool { didSet { refresh() } }
  override var isHighlighted: Bool { didSet { refresh() } }
  override var isSelected: Bool { didSet { refresh() } }

  private func refresh() {
    for (index, star) in stars.enumerated() {
      star.tintColor = !isEnabled ? .systemGray3 : index < rating ? .systemYellow : .systemGray4
    }
    backgroundColor = isHighlighted ? .systemGray5 : isSelected ? UIColor.systemBlue.withAlphaComponent(0.15) : .clear
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let size = min(bounds.height - 8, (bounds.width - 8) / 5)
    for (index, star) in stars.enumerated() {
      star.frame = CGRect(x: 4 + CGFloat(index) * size, y: (bounds.height - size) / 2, width: size, height: size)
    }
  }
}

/// A view that draws itself in `draw(_:)` with a closure, for Core Graphics and UIBezierPath samples.
final class KitDrawView: UIView {
  private let drawing: (CGRect) -> Void

  init(_ drawing: @escaping (CGRect) -> Void) {
    self.drawing = drawing
    super.init(frame: .zero)
    backgroundColor = .clear
    contentMode = .redraw
  }

  required init?(coder: NSCoder) { fatalError() }

  override func draw(_ rect: CGRect) { drawing(bounds) }
}

@MainActor
extension UIKitGraphicsFamily {
  static var drawScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.custom-drawing", components: ["UIView.draw", "UIBezierPath"]) {
      SampleGridViewController("UIView.draw(_:) / UIBezierPath", [
        Sample(id: "UIBezierPath#roundedRect-fill", caption: "roundedRect fill + stroke") {
          KitDrawView { r in
            let path = UIBezierPath(roundedRect: r.insetBy(dx: 8, dy: 8), cornerRadius: 18)
            UIColor.systemBlue.setFill(); path.fill()
            UIColor.systemIndigo.setStroke(); path.lineWidth = 4; path.stroke()
          }
        },
        Sample(id: "UIBezierPath#arcs", caption: "arcs, round caps") {
          KitDrawView { r in
            let center = CGPoint(x: r.midX, y: r.midY)
            for (index, color) in [UIColor.systemRed, .systemGreen, .systemBlue].enumerated() {
              let path = UIBezierPath(arcCenter: center, radius: 45 - CGFloat(index) * 14, startAngle: -.pi / 2, endAngle: .pi * (0.9 - CGFloat(index) * 0.35), clockwise: true)
              path.lineWidth = 10; path.lineCapStyle = .round
              color.setStroke(); path.stroke()
            }
          }
        },
        Sample(id: "UIBezierPath#dashed-curve", caption: "dashed quad curve") {
          KitDrawView { r in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: r.minX + 10, y: r.maxY - 15))
            path.addQuadCurve(to: CGPoint(x: r.maxX - 10, y: r.maxY - 15), controlPoint: CGPoint(x: r.midX, y: r.minY - 30))
            path.setLineDash([8, 6], count: 2, phase: 0)
            path.lineWidth = 3
            UIColor.systemOrange.setStroke(); path.stroke()
          }
        },
        Sample(id: "UIBezierPath#clip-image", caption: "addClip to oval, draw image") {
          KitDrawView { r in
            UIBezierPath(ovalIn: r.insetBy(dx: 30, dy: 5)).addClip()
            UIKitKit.photo.draw(in: r)
          }
        },
        Sample(id: "UIView.draw#gradient", caption: "CGContext linear gradient") {
          KitDrawView { r in
            guard let context = UIGraphicsGetCurrentContext(),
                  let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: [UIColor.systemPink.cgColor, UIColor.systemYellow.cgColor] as CFArray, locations: [0, 1]) else { return }
            UIBezierPath(roundedRect: r, cornerRadius: 12).addClip()
            context.drawLinearGradient(gradient, start: CGPoint(x: r.minX, y: r.minY), end: CGPoint(x: r.maxX, y: r.maxY), options: [])
          }
        },
        Sample(id: "UIView.draw#text", caption: "NSString.draw(in:) text") {
          KitDrawView { r in
            UIColor.secondarySystemBackground.setFill(); UIBezierPath(rect: r).fill()
            let style = NSMutableParagraphStyle(); style.alignment = .center
            ("Drawn text\nin draw(_:)" as NSString).draw(in: r.insetBy(dx: 8, dy: 28), withAttributes: [
              .font: UIFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: UIColor.label, .paragraphStyle: style,
            ])
          }
        },
        Sample(id: "UIView.draw#chart", caption: "bar chart with axis lines") {
          KitDrawView { r in
            let values: [CGFloat] = [0.3, 0.8, 0.55, 0.95, 0.4, 0.7]
            let width = (r.width - 20) / CGFloat(values.count)
            for (index, value) in values.enumerated() {
              let bar = CGRect(x: r.minX + 14 + CGFloat(index) * width, y: r.maxY - 8 - value * (r.height - 16), width: width - 6, height: value * (r.height - 16))
              (index % 2 == 0 ? UIColor.systemTeal : UIColor.systemBlue).setFill()
              UIBezierPath(roundedRect: bar, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: 4, height: 4)).fill()
            }
            let axis = UIBezierPath()
            axis.move(to: CGPoint(x: r.minX + 8, y: r.minY + 4)); axis.addLine(to: CGPoint(x: r.minX + 8, y: r.maxY - 8)); axis.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 8))
            UIColor.label.setStroke(); axis.lineWidth = 1.5; axis.stroke()
          }
        },
        Sample(id: "UIView.draw#symbols", caption: "SF Symbol images drawn tinted") {
          KitDrawView { r in
            for (index, (symbol, color)) in [("star.fill", UIColor.systemYellow), ("bolt.fill", .systemOrange), ("leaf.fill", .systemGreen)].enumerated() {
              let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 36))?.withTintColor(color, renderingMode: .alwaysOriginal)
              image?.draw(at: CGPoint(x: r.minX + 12 + CGFloat(index) * 56, y: r.midY - 20))
            }
          }
        },
        Sample(id: "UIBezierPath#evenOdd-shadow", caption: "evenOdd fill with CGContext shadow", width: .full, height: 100) {
          KitDrawView { r in
            let context = UIGraphicsGetCurrentContext()
            context?.setShadow(offset: CGSize(width: 0, height: 4), blur: 8, color: UIColor.black.withAlphaComponent(0.4).cgColor)
            let path = UIBezierPath(roundedRect: r.insetBy(dx: 40, dy: 14), cornerRadius: 20)
            path.append(UIBezierPath(ovalIn: CGRect(x: r.midX - 25, y: r.midY - 25, width: 50, height: 50)))
            path.usesEvenOddFillRule = true
            UIColor.systemPurple.setFill(); path.fill()
          }
        },
      ])
    }
  }

  static var viewScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.view", components: ["UIView", "UIControl"]) {
      SampleGridViewController("UIView / UIControl", [
        Sample(id: "UIView#background", caption: "backgroundColor") { layerBox(.systemTeal) },
        Sample(id: "UIView#alpha", caption: "alpha 0.4") { let v = layerBox(.systemOrange); v.alpha = 0.4; return v },
        Sample(id: "UIView#nested", caption: "nested subviews") {
          let inner = UIView(); inner.backgroundColor = .systemIndigo
          let dot = UIView(); dot.backgroundColor = .systemYellow
          return KitLayoutView([inner, dot]) { host in
            host.backgroundColor = .systemGray5
            inner.frame = host.bounds.insetBy(dx: 20, dy: 20)
            dot.frame = CGRect(x: host.bounds.midX - 15, y: host.bounds.midY - 15, width: 30, height: 30)
          }
        },
        Sample(id: "UIView#clipsToBounds", caption: "clipsToBounds child overflow") {
          let child = UIView(); child.backgroundColor = .systemPink
          let v = KitLayoutView([child]) { host in child.frame = CGRect(x: host.bounds.width * 0.5, y: 20, width: host.bounds.width, height: 140) }
          v.backgroundColor = .systemGray4
          v.clipsToBounds = true
          return v
        },
        Sample(id: "UIView#transform", caption: "rotated 15° scaled 0.8", marksView: false) {
          let child = UIView(); child.backgroundColor = .systemGreen
          child.transform = CGAffineTransform(rotationAngle: .pi / 12).scaledBy(x: 0.8, y: 0.8)
          child.coverage("UIView#transform")
          return KitLayoutView([child]) { host in
            child.bounds = CGRect(x: 0, y: 0, width: host.bounds.width - 40, height: host.bounds.height - 30)
            child.center = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
          }
        },
        Sample(id: "UIView#tintColor", caption: "tintColor orange on symbol") {
          let image = UIImageView(image: UIImage(systemName: "heart.fill"))
          image.contentMode = .scaleAspectFit
          image.tintColor = .systemOrange
          return image
        },
        Sample(id: "UIView#dark-override", caption: "overrideUserInterfaceStyle dark") {
          let v = UIView(); v.overrideUserInterfaceStyle = .dark; v.backgroundColor = .secondarySystemBackground
          let text = UIKitKit.label("Dark subtree", weight: .semibold)
          let host = KitLayoutView([v, text]) { host in v.frame = host.bounds; text.frame = host.bounds.insetBy(dx: 12, dy: 40) }
          host.overrideUserInterfaceStyle = .dark
          return host
        },
        Sample(id: "UIView#hairline", caption: "1 px separator lines") {
          let lines = (0 ..< 4).map { _ in UIView() }
          lines.forEach { $0.backgroundColor = .separator }
          return KitLayoutView(lines) { host in
            let px = 1 / (host.window?.screen.scale ?? 3)
            for (index, line) in lines.enumerated() { line.frame = CGRect(x: 0, y: 20 + CGFloat(index) * 24, width: host.bounds.width, height: px) }
          }
        },
        Sample(id: "UIControl#custom", caption: "custom control, 3 of 5") { StarRatingControl() },
        Sample(id: "UIControl#selected", caption: "isSelected") { let c = StarRatingControl(); c.rating = 4; c.isSelected = true; return c },
        Sample(id: "UIControl#highlighted", caption: "isHighlighted") { let c = StarRatingControl(); c.isHighlighted = true; return c },
        Sample(id: "UIControl#disabled", caption: "isEnabled false") { let c = StarRatingControl(); c.isEnabled = false; return c },
      ])
    }
  }

  static var layerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.layer", components: ["CALayer"]) {
      SampleGridViewController("CALayer", [
        Sample(id: "CALayer#sublayer", caption: "sublayer backgroundColor", height: 100) { sublayerBox { $0.backgroundColor = UIColor.systemPurple.cgColor } },
        Sample(id: "CALayer.border#width3", caption: "borderWidth 3", height: 100) {
          layerBox(.systemBackground) { $0.borderWidth = 3; $0.borderColor = UIColor.systemBlue.cgColor }
        },
        Sample(id: "CALayer.cornerRadius#20", caption: "cornerRadius 20", height: 100) { layerBox(.systemIndigo) { $0.cornerRadius = 20 } },
        Sample(id: "CALayer.cornerCurve#continuous", caption: "cornerRadius 44 continuous", height: 100) {
          layerBox(.systemIndigo) { $0.cornerRadius = 44; $0.cornerCurve = .continuous }
        },
        Sample(id: "CALayer.maskedCorners#top", caption: "maskedCorners top only", height: 100) {
          layerBox(.systemMint) { $0.cornerRadius = 30; $0.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner] }
        },
        Sample(id: "CALayer.shadow#soft", caption: "shadow radius 10 offset 6", height: 100) {
          sublayerBox(inset: 18) {
            $0.backgroundColor = UIColor.systemBackground.cgColor; $0.cornerRadius = 12
            $0.shadowColor = UIColor.black.cgColor; $0.shadowOpacity = 0.35; $0.shadowRadius = 10; $0.shadowOffset = CGSize(width: 0, height: 6)
          }
        },
        Sample(id: "CALayer.shadowPath#ellipse", caption: "shadowPath ellipse", height: 100) {
          let layer = CALayer()
          layer.backgroundColor = UIColor.systemYellow.cgColor
          layer.shadowOpacity = 0.6; layer.shadowRadius = 6; layer.shadowColor = UIColor.black.cgColor
          return KitLayerHostView([layer]) { host in
            layer.frame = host.bounds.insetBy(dx: 30, dy: 14)
            layer.shadowPath = UIBezierPath(ovalIn: CGRect(x: 0, y: layer.bounds.height - 6, width: layer.bounds.width, height: 18)).cgPath
          }
        },
        Sample(id: "CALayer.mask#circle", caption: "mask layer circle on photo", height: 100) {
          let image = UIKitKit.photoBackdrop()
          let mask = CAShapeLayer()
          image.layer.mask = mask
          return KitLayoutView([image]) { host in
            image.frame = host.bounds
            let side = min(host.bounds.width, host.bounds.height)
            mask.frame = image.bounds
            mask.path = UIBezierPath(ovalIn: CGRect(x: (host.bounds.width - side) / 2, y: 0, width: side, height: side)).cgPath
          }
        },
        Sample(id: "CALayer.opacity#50", caption: "opacity 0.5 over stripes", height: 100) {
          let stripes = UIKitKit.stripes(4, height: 25)
          let top = CALayer(); top.backgroundColor = UIColor.systemRed.cgColor; top.opacity = 0.5
          let host = KitLayoutView([stripes]) { host in stripes.frame = host.bounds; top.frame = host.bounds.insetBy(dx: 20, dy: 20) }
          host.layer.addSublayer(top)
          return host
        },
        Sample(id: "CALayer.contents#image", caption: "contents CGImage aspect fill", height: 100) {
          layerBox(.clear) {
            $0.contents = UIKitKit.photo.cgImage; $0.contentsGravity = .resizeAspectFill; $0.masksToBounds = true; $0.cornerRadius = 8
          }
        },
        Sample(id: "CALayer.transform#rotate", caption: "affine rotation 20°", height: 100) {
          sublayerBox(inset: 24) {
            $0.backgroundColor = UIColor.systemOrange.cgColor
            $0.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 9))
          }
        },
        Sample(id: "CALayer.border#pill", caption: "border + cornerRadius pill", height: 100) {
          let layer = CALayer()
          layer.borderColor = UIColor.systemGreen.cgColor; layer.borderWidth = 2; layer.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.15).cgColor
          return KitLayerHostView([layer]) { host in
            layer.frame = CGRect(x: 0, y: host.bounds.midY - 22, width: host.bounds.width, height: 44); layer.cornerRadius = 22
          }
        },
      ])
    }
  }

  static func cube(side: CGFloat) -> CATransformLayer {
    let cube = CATransformLayer()
    let colors: [UIColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple]
    let transforms: [CATransform3D] = [
      CATransform3DMakeTranslation(0, 0, side / 2),
      CATransform3DRotate(CATransform3DMakeTranslation(side / 2, 0, 0), .pi / 2, 0, 1, 0),
      CATransform3DRotate(CATransform3DMakeTranslation(0, -side / 2, 0), .pi / 2, 1, 0, 0),
      CATransform3DRotate(CATransform3DMakeTranslation(0, side / 2, 0), -.pi / 2, 1, 0, 0),
      CATransform3DRotate(CATransform3DMakeTranslation(-side / 2, 0, 0), -.pi / 2, 0, 1, 0),
      CATransform3DRotate(CATransform3DMakeTranslation(0, 0, -side / 2), .pi, 0, 1, 0),
    ]
    for (color, transform) in zip(colors, transforms) {
      let face = CALayer()
      face.bounds = CGRect(x: 0, y: 0, width: side, height: side)
      face.backgroundColor = color.withAlphaComponent(0.9).cgColor
      face.transform = transform
      cube.addSublayer(face)
    }
    var tilt = CATransform3DIdentity
    tilt.m34 = -1 / 400
    tilt = CATransform3DRotate(tilt, .pi / 6, 1, 0, 0)
    cube.transform = CATransform3DRotate(tilt, .pi / 5, 0, 1, 0)
    return cube
  }

  static var layer3DScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.layer3d", components: ["CATransformLayer", "CALayer"], states: [
      CoverageState("initial"),
      CoverageState("spinning", hold: 5) { controller in
        guard let cube = controller.sampleView("CATransformLayer#cube")?.layer.sublayers?.first else { return }
        let spin = CABasicAnimation(keyPath: "sublayerTransform.rotation.y")
        spin.fromValue = 0; spin.toValue = 2 * Double.pi; spin.duration = 3; spin.repeatCount = .infinity
        cube.add(spin, forKey: "spin")
      },
    ]) {
      SampleGridViewController("CATransformLayer / 3D transforms", [
        Sample(id: "CALayer.transform#perspective-y", caption: "m34 + rotate Y 45°") {
          sublayerBox(inset: 20) {
            $0.backgroundColor = UIColor.systemBlue.cgColor
            var t = CATransform3DIdentity; t.m34 = -1 / 300
            $0.transform = CATransform3DRotate(t, .pi / 4, 0, 1, 0)
          }
        },
        Sample(id: "CALayer.transform#perspective-x", caption: "m34 + rotate X 50°") {
          sublayerBox(inset: 20) {
            $0.contents = UIKitKit.photo.cgImage; $0.contentsGravity = .resizeAspectFill; $0.masksToBounds = true
            var t = CATransform3DIdentity; t.m34 = -1 / 300
            $0.transform = CATransform3DRotate(t, .pi * 5 / 18, 1, 0, 0)
          }
        },
        Sample(id: "CALayer.sublayerTransform#cards", caption: "sublayerTransform, 3 cards") {
          let host = KitLayerHostView([]) { host in
            for (index, card) in (host.layer.sublayers ?? []).enumerated() {
              card.bounds = CGRect(x: 0, y: 0, width: 80, height: 60)
              card.position = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
              card.zPosition = CGFloat(index) * 30
              card.transform = CATransform3DMakeTranslation(CGFloat(index - 1) * 30, 0, CGFloat(index) * 30)
            }
          }
          for color in [UIColor.systemRed, .systemGreen, .systemBlue] {
            let card = CALayer(); card.backgroundColor = color.cgColor; card.cornerRadius = 8; host.layer.addSublayer(card)
          }
          var t = CATransform3DIdentity; t.m34 = -1 / 400
          host.layer.sublayerTransform = CATransform3DRotate(t, -.pi / 5, 0, 1, 0)
          return host
        },
        Sample(id: "CALayer.isDoubleSided#false", caption: "back face hidden (only left shows)") {
          let front = CALayer(); front.backgroundColor = UIColor.systemTeal.cgColor
          let back = CALayer(); back.backgroundColor = UIColor.systemRed.cgColor; back.isDoubleSided = false
          back.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
          return KitLayerHostView([front, back]) { host in
            front.frame = CGRect(x: 10, y: 20, width: host.bounds.width / 2 - 20, height: host.bounds.height - 40)
            back.frame = front.frame.offsetBy(dx: host.bounds.width / 2, dy: 0)
          }
        },
        Sample(id: "CATransformLayer#cube", caption: "CATransformLayer cube", width: .full, height: 180) {
          let cube = cube(side: 90)
          return KitLayerHostView([cube]) { host in cube.position = CGPoint(x: host.bounds.midX, y: host.bounds.midY) }
            .tagged("CATransformLayer#cube")
        },
        Sample(id: "CATransformLayer#planes", caption: "transform layer with z-spaced planes", width: .full, height: 140) {
          let group = CATransformLayer()
          for (index, color) in [UIColor.systemYellow, .systemOrange, .systemPink].enumerated() {
            let plane = CALayer()
            plane.bounds = CGRect(x: 0, y: 0, width: 140, height: 80)
            plane.backgroundColor = color.withAlphaComponent(0.85).cgColor
            plane.cornerRadius = 10
            plane.transform = CATransform3DMakeTranslation(CGFloat(index) * 40, 0, CGFloat(index) * -60)
            group.addSublayer(plane)
          }
          var t = CATransform3DIdentity; t.m34 = -1 / 500
          group.transform = CATransform3DRotate(t, .pi / 4, 0, 1, 0)
          return KitLayerHostView([group]) { host in group.position = CGPoint(x: host.bounds.midX - 40, y: host.bounds.midY) }
        },
      ])
    }
  }

  static func shape(_ configure: @escaping (CAShapeLayer, CGRect) -> Void) -> UIView {
    let shape = CAShapeLayer()
    return KitLayerHostView([shape]) { host in shape.frame = host.bounds; configure(shape, host.bounds.insetBy(dx: 8, dy: 8)) }
  }

  static func star(in rect: CGRect, points: Int = 5) -> UIBezierPath {
    let path = UIBezierPath()
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let outer = min(rect.width, rect.height) / 2
    for index in 0 ..< points * 2 {
      let radius = index % 2 == 0 ? outer : outer * 0.45
      let angle = CGFloat(index) * .pi / CGFloat(points) - .pi / 2
      let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
      index == 0 ? path.move(to: point) : path.addLine(to: point)
    }
    path.close()
    return path
  }

  static var shapeScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.shape", components: ["CAShapeLayer"], states: [
      CoverageState("initial"),
      CoverageState("stroke-animating", hold: 5) { controller in
        guard let ring = controller.sampleView("CAShapeLayer#strokeEnd")?.layer.sublayers?.last else { return }
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0; draw.toValue = 1; draw.duration = 1.5; draw.repeatCount = .infinity
        ring.add(draw, forKey: "draw")
        guard let dash = controller.sampleView("CAShapeLayer#lineDash")?.layer.sublayers?.first else { return }
        let march = CABasicAnimation(keyPath: "lineDashPhase")
        march.fromValue = 0; march.toValue = 30; march.duration = 0.8; march.repeatCount = .infinity
        dash.add(march, forKey: "march")
      },
    ]) {
      SampleGridViewController("CAShapeLayer", [
        Sample(id: "CAShapeLayer#fill", caption: "fill, rounded rect") {
          shape { s, r in s.path = UIBezierPath(roundedRect: r, cornerRadius: 16).cgPath; s.fillColor = UIColor.systemBlue.cgColor }
        },
        Sample(id: "CAShapeLayer#stroke", caption: "stroke only, width 4") {
          shape { s, r in
            s.path = UIBezierPath(ovalIn: r.insetBy(dx: 30, dy: 4)).cgPath
            s.fillColor = nil; s.strokeColor = UIColor.systemRed.cgColor; s.lineWidth = 4
          }
        },
        Sample(id: "CAShapeLayer#fill-stroke", caption: "fill + stroke star") {
          shape { s, r in
            s.path = star(in: r).cgPath
            s.fillColor = UIColor.systemYellow.cgColor; s.strokeColor = UIColor.systemOrange.cgColor; s.lineWidth = 3; s.lineJoin = .round
          }
        },
        Sample(id: "CAShapeLayer#evenOdd", caption: "fillRule evenOdd ring") {
          shape { s, r in
            let path = UIBezierPath(ovalIn: r.insetBy(dx: 30, dy: 0))
            path.append(UIBezierPath(ovalIn: r.insetBy(dx: 55, dy: 25)))
            s.path = path.cgPath; s.fillRule = .evenOdd; s.fillColor = UIColor.systemPurple.cgColor
          }
        },
        Sample(id: "CAShapeLayer#lineDash", caption: "lineDashPattern 10,5") {
          shape { s, r in
            s.path = UIBezierPath(roundedRect: r, cornerRadius: 12).cgPath
            s.fillColor = nil; s.strokeColor = UIColor.label.cgColor; s.lineWidth = 2; s.lineDashPattern = [10, 5]
          }.tagged("CAShapeLayer#lineDash")
        },
        Sample(id: "CAShapeLayer#strokeEnd", caption: "progress ring strokeEnd 0.65") {
          let track = CAShapeLayer(), ring = CAShapeLayer()
          return KitLayerHostView([track, ring]) { host in
            let side = min(host.bounds.width, host.bounds.height) - 20
            let rect = CGRect(x: host.bounds.midX - side / 2, y: host.bounds.midY - side / 2, width: side, height: side)
            let path = UIBezierPath(arcCenter: CGPoint(x: rect.midX, y: rect.midY), radius: side / 2, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true)
            for (layer, color) in [(track, UIColor.systemGray5), (ring, UIColor.systemGreen)] {
              layer.frame = host.bounds; layer.path = path.cgPath; layer.fillColor = nil
              layer.strokeColor = color.cgColor; layer.lineWidth = 10; layer.lineCap = .round
            }
            ring.strokeEnd = 0.65
          }.tagged("CAShapeLayer#strokeEnd")
        },
        Sample(id: "CAShapeLayer#lineCap", caption: "butt, round, square caps") {
          let lines = (0 ..< 3).map { _ in CAShapeLayer() }
          return KitLayerHostView(lines) { host in
            for (index, (line, cap)) in zip(lines, [CAShapeLayerLineCap.butt, .round, .square]).enumerated() {
              let y = 25 + CGFloat(index) * 30
              let path = UIBezierPath(); path.move(to: CGPoint(x: 20, y: y)); path.addLine(to: CGPoint(x: host.bounds.width - 20, y: y))
              line.frame = host.bounds; line.path = path.cgPath; line.lineWidth = 14; line.lineCap = cap
              line.strokeColor = UIColor.systemTeal.cgColor
            }
          }
        },
        Sample(id: "CAShapeLayer#curve", caption: "bezier wave, stroke 3") {
          shape { s, r in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: r.minX, y: r.midY))
            path.addCurve(to: CGPoint(x: r.midX, y: r.midY), controlPoint1: CGPoint(x: r.minX + r.width / 4, y: r.minY), controlPoint2: CGPoint(x: r.midX - r.width / 4, y: r.minY))
            path.addCurve(to: CGPoint(x: r.maxX, y: r.midY), controlPoint1: CGPoint(x: r.midX + r.width / 4, y: r.maxY), controlPoint2: CGPoint(x: r.maxX - r.width / 4, y: r.maxY))
            s.path = path.cgPath; s.fillColor = nil; s.strokeColor = UIColor.systemIndigo.cgColor; s.lineWidth = 3
          }
        },
        Sample(id: "CAShapeLayer#pie", caption: "pie chart wedges", width: .full, height: 130) {
          let wedges = (0 ..< 4).map { _ in CAShapeLayer() }
          return KitLayerHostView(wedges) { host in
            let center = CGPoint(x: host.bounds.midX, y: host.bounds.midY), radius = host.bounds.height / 2 - 5
            var start = -CGFloat.pi / 2
            for (wedge, (share, color)) in zip(wedges, [(0.4, UIColor.systemBlue), (0.25, .systemOrange), (0.2, .systemGreen), (0.15, .systemPink)]) {
              let end = start + 2 * .pi * share
              let path = UIBezierPath(); path.move(to: center)
              path.addArc(withCenter: center, radius: radius, startAngle: start, endAngle: end, clockwise: true); path.close()
              wedge.frame = host.bounds; wedge.path = path.cgPath; wedge.fillColor = color.cgColor
              wedge.strokeColor = UIColor.systemBackground.cgColor; wedge.lineWidth = 2
              start = end
            }
          }
        },
      ])
    }
  }

  static func gradient(_ configure: @escaping (CAGradientLayer) -> Void) -> UIView {
    let gradient = CAGradientLayer()
    configure(gradient)
    return KitLayerHostView([gradient])
  }

  static var gradientScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.gradient", components: ["CAGradientLayer"]) {
      SampleGridViewController("CAGradientLayer", [
        Sample(id: "CAGradientLayer#axial-vertical", caption: "axial top to bottom") {
          gradient { $0.colors = [UIColor.systemBlue.cgColor, UIColor.systemPurple.cgColor] }
        },
        Sample(id: "CAGradientLayer#axial-diagonal", caption: "axial diagonal") {
          gradient {
            $0.colors = [UIColor.systemOrange.cgColor, UIColor.systemPink.cgColor]
            $0.startPoint = CGPoint(x: 0, y: 0); $0.endPoint = CGPoint(x: 1, y: 1)
          }
        },
        Sample(id: "CAGradientLayer#locations", caption: "4 stops with locations") {
          gradient {
            $0.colors = [UIColor.systemRed, .systemYellow, .systemGreen, .systemBlue].map(\.cgColor)
            $0.locations = [0, 0.2, 0.5, 1]; $0.startPoint = CGPoint(x: 0, y: 0.5); $0.endPoint = CGPoint(x: 1, y: 0.5)
          }
        },
        Sample(id: "CAGradientLayer#radial", caption: "type radial") {
          gradient {
            $0.type = .radial; $0.colors = [UIColor.white.cgColor, UIColor.systemTeal.cgColor, UIColor.systemIndigo.cgColor]
            $0.startPoint = CGPoint(x: 0.5, y: 0.5); $0.endPoint = CGPoint(x: 1, y: 1)
          }
        },
        Sample(id: "CAGradientLayer#conic", caption: "type conic") {
          gradient {
            $0.type = .conic
            $0.colors = [UIColor.systemRed, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .systemRed].map(\.cgColor)
            $0.startPoint = CGPoint(x: 0.5, y: 0.5); $0.endPoint = CGPoint(x: 0.5, y: 0)
          }
        },
        Sample(id: "CAGradientLayer#rounded", caption: "rounded, masksToBounds") {
          gradient {
            $0.colors = [UIColor.systemMint.cgColor, UIColor.systemCyan.cgColor]
            $0.cornerRadius = 24; $0.masksToBounds = true
          }
        },
        Sample(id: "CAGradientLayer#scrim", caption: "clear-to-black scrim over photo") {
          let image = UIKitKit.photoBackdrop()
          let scrim = CAGradientLayer()
          scrim.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.85).cgColor]
          let title = UIKitKit.label("Caption on scrim", size: 14, weight: .semibold, color: .white)
          let host = KitLayoutView([image, title]) { host in
            image.frame = host.bounds; scrim.frame = host.bounds; title.frame = CGRect(x: 10, y: host.bounds.height - 28, width: host.bounds.width - 20, height: 20)
          }
          image.layer.addSublayer(scrim)
          return host
        },
        Sample(id: "CAGradientLayer#text-mask", caption: "gradient masked by text") {
          let gradientLayer = CAGradientLayer()
          gradientLayer.colors = [UIColor.systemPink.cgColor, UIColor.systemBlue.cgColor]
          gradientLayer.startPoint = CGPoint(x: 0, y: 0.5); gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
          let text = CATextLayer()
          text.string = "Gradient"; text.fontSize = 36; text.font = UIFont.systemFont(ofSize: 36, weight: .heavy)
          text.alignmentMode = .center; text.contentsScale = 3
          gradientLayer.mask = text
          return KitLayerHostView([gradientLayer]) { host in
            gradientLayer.frame = host.bounds; text.frame = CGRect(x: 0, y: host.bounds.midY - 24, width: host.bounds.width, height: 48)
          }
        },
        Sample(id: "CAGradientLayer#hard-stops", caption: "hard stops (stripes)", width: .full, height: 60) {
          gradient {
            $0.colors = [UIColor.systemRed, .systemRed, .systemBlue, .systemBlue, .systemGreen, .systemGreen].map(\.cgColor)
            $0.locations = [0, 0.33, 0.33, 0.66, 0.66, 1]; $0.startPoint = CGPoint(x: 0, y: 0.5); $0.endPoint = CGPoint(x: 1, y: 0.5)
          }
        },
      ])
    }
  }

  static func replicatorDots(count: Int, rotate: Bool) -> UIView {
    let replicator = CAReplicatorLayer()
    let dot = CALayer()
    dot.backgroundColor = UIColor.systemBlue.cgColor
    replicator.addSublayer(dot)
    replicator.instanceCount = count
    replicator.instanceColor = UIColor.white.cgColor
    replicator.instanceBlueOffset = -0.08
    replicator.instanceRedOffset = -0.04
    return KitLayerHostView([replicator]) { host in
      replicator.frame = host.bounds
      if rotate {
        dot.frame = CGRect(x: host.bounds.midX - 6, y: 8, width: 12, height: 12)
        dot.cornerRadius = 6
        replicator.instanceTransform = CATransform3DMakeRotation(2 * .pi / CGFloat(count), 0, 0, 1)
      } else {
        dot.frame = CGRect(x: 6, y: host.bounds.midY - 10, width: 20, height: 20)
        dot.cornerRadius = 4
        replicator.instanceTransform = CATransform3DMakeTranslation((host.bounds.width - 12) / CGFloat(count), 0, 0)
      }
    }
  }

  static func emitter(_ configure: @escaping (CAEmitterLayer, CGRect) -> Void) -> UIView {
    let emitter = CAEmitterLayer()
    emitter.seed = 42
    let host = KitLayerHostView([emitter]) { host in emitter.frame = host.bounds; configure(emitter, host.bounds) }
    host.clipsToBounds = true
    return host
  }

  static func particle(_ color: UIColor, symbol: String = "circle.fill", birthRate: Float = 12) -> CAEmitterCell {
    let cell = CAEmitterCell()
    cell.contents = UIImage(systemName: symbol)?.withTintColor(color, renderingMode: .alwaysOriginal)
      .applyingSymbolConfiguration(.init(pointSize: 10))?.pngData().flatMap(UIImage.init(data:))?.cgImage
    cell.birthRate = birthRate
    cell.lifetime = 4
    cell.velocity = 40
    cell.velocityRange = 20
    cell.emissionRange = .pi / 4
    cell.yAcceleration = 15
    cell.spin = 2
    cell.scale = 0.8
    return cell
  }

  static var replicatorScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.replicator-emitter", components: ["CAReplicatorLayer", "CAEmitterLayer"], states: [
      CoverageState("initial"),
      CoverageState("animating", hold: 5) { controller in
        guard let replicator = controller.sampleView("CAReplicatorLayer#spinner")?.layer.sublayers?.first as? CAReplicatorLayer,
              let dot = replicator.sublayers?.first else { return }
        replicator.instanceDelay = 1.0 / Double(replicator.instanceCount)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1; fade.toValue = 0.1; fade.duration = 1; fade.repeatCount = .infinity
        dot.add(fade, forKey: "fade")
      },
    ]) {
      SampleGridViewController("CAReplicatorLayer / CAEmitterLayer", [
        Sample(id: "CAReplicatorLayer#row", caption: "row, instanceTransform + color offsets") { replicatorDots(count: 7, rotate: false) },
        Sample(id: "CAReplicatorLayer#spinner", caption: "ring of 12 (spinner)") { replicatorDots(count: 12, rotate: true).tagged("CAReplicatorLayer#spinner") },
        Sample(id: "CAReplicatorLayer#grid", caption: "nested replicators, 5×3 grid") {
          let rows = CAReplicatorLayer(), columns = CAReplicatorLayer(), cell = CALayer()
          cell.backgroundColor = UIColor.systemOrange.cgColor; cell.cornerRadius = 4
          columns.addSublayer(cell); rows.addSublayer(columns)
          columns.instanceCount = 5; rows.instanceCount = 3
          rows.instanceAlphaOffset = -0.25
          return KitLayerHostView([rows]) { host in
            rows.frame = host.bounds; columns.frame = host.bounds
            cell.frame = CGRect(x: 8, y: 8, width: 26, height: 26)
            columns.instanceTransform = CATransform3DMakeTranslation((host.bounds.width - 16) / 5, 0, 0)
            rows.instanceTransform = CATransform3DMakeTranslation(0, 32, 0)
          }
        },
        Sample(id: "CAReplicatorLayer#reflection", caption: "mirrored photo reflection") {
          let replicator = CAReplicatorLayer(), image = CALayer()
          image.contents = UIKitKit.photo.cgImage; image.contentsGravity = .resizeAspectFill; image.masksToBounds = true
          replicator.addSublayer(image); replicator.instanceCount = 2; replicator.instanceAlphaOffset = -0.6
          return KitLayerHostView([replicator]) { host in
            replicator.frame = host.bounds
            image.frame = CGRect(x: 20, y: 0, width: host.bounds.width - 40, height: host.bounds.height / 2)
            replicator.instanceTransform = CATransform3DMakeScale(1, -1, 1)
          }
        },
        Sample(id: "CAEmitterLayer#point", caption: "point emitter, 3 cells", width: .full, height: 160) {
          emitter { e, r in
            e.emitterPosition = CGPoint(x: r.midX, y: r.minY + 20); e.emitterShape = .point
            e.emitterCells = [particle(.systemRed), particle(.systemBlue, symbol: "star.fill"), particle(.systemGreen, symbol: "heart.fill")]
            e.emitterCells?.forEach { $0.emissionLongitude = .pi / 2; $0.emissionRange = .pi / 3 }
          }
        },
        Sample(id: "CAEmitterLayer#line", caption: "line emitter (snow)", width: .full, height: 160) {
          let host = emitter { e, r in
            e.emitterPosition = CGPoint(x: r.midX, y: r.minY); e.emitterShape = .line; e.emitterSize = CGSize(width: r.width, height: 1)
            let flake = particle(.white, symbol: "snowflake", birthRate: 20)
            flake.velocity = 30; flake.emissionLongitude = .pi; flake.yAcceleration = 10
            e.emitterCells = [flake]
          }
          host.backgroundColor = .systemIndigo
          return host
        },
      ])
    }
  }

  static func textLayer(_ configure: @escaping (CATextLayer) -> Void) -> UIView {
    let text = CATextLayer()
    text.contentsScale = 3
    text.foregroundColor = UIColor.label.cgColor
    text.fontSize = 17
    configure(text)
    return KitLayerHostView([text]) { host in text.frame = host.bounds.insetBy(dx: 4, dy: 8) }
  }

  static var textLayerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.text-layer", components: ["CATextLayer"]) {
      SampleGridViewController("CATextLayer", [
        Sample(id: "CATextLayer#plain", caption: "plain string, 17 pt") { textLayer { $0.string = "Hello, layer" } },
        Sample(id: "CATextLayer#font", caption: "bold 24, colored") {
          textLayer { $0.string = "Bold 24"; $0.font = UIFont.boldSystemFont(ofSize: 24); $0.fontSize = 24; $0.foregroundColor = UIColor.systemBlue.cgColor }
        },
        Sample(id: "CATextLayer#attributed", caption: "NSAttributedString runs") {
          textLayer {
            let string = NSMutableAttributedString(string: "Red ", attributes: [.foregroundColor: UIColor.systemRed, .font: UIFont.systemFont(ofSize: 18)])
            string.append(NSAttributedString(string: "Bold ", attributes: [.font: UIFont.boldSystemFont(ofSize: 18), .foregroundColor: UIColor.label]))
            string.append(NSAttributedString(string: "Under", attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue, .font: UIFont.systemFont(ofSize: 18), .foregroundColor: UIColor.systemGreen]))
            $0.string = string
          }
        },
        Sample(id: "CATextLayer#center", caption: "alignmentMode center") { textLayer { $0.string = "Centered"; $0.alignmentMode = .center } },
        Sample(id: "CATextLayer#right", caption: "alignmentMode right") { textLayer { $0.string = "Right"; $0.alignmentMode = .right } },
        Sample(id: "CATextLayer#wrapped", caption: "isWrapped, 4 lines") {
          textLayer { $0.string = "A text layer that wraps across several lines inside its bounds."; $0.isWrapped = true; $0.fontSize = 15 }
        },
        Sample(id: "CATextLayer#truncated", caption: "truncationMode end") {
          textLayer { $0.string = "A very long single line that truncates at the end"; $0.truncationMode = .end; $0.fontSize = 15 }
        },
        Sample(id: "CATextLayer#on-color", caption: "white on purple, background") {
          textLayer {
            $0.string = "Badge"; $0.foregroundColor = UIColor.white.cgColor; $0.backgroundColor = UIColor.systemPurple.cgColor
            $0.cornerRadius = 10; $0.alignmentMode = .center; $0.fontSize = 28
          }
        },
      ])
    }
  }

  static func blurTile(_ style: UIBlurEffect.Style, _ id: String) -> UIView {
    let backdrop = UIKitKit.photoBackdrop()
    let blur = UIVisualEffectView(effect: UIBlurEffect(style: style))
    blur.coverage(id)
    let text = UIKitKit.label("Blur", weight: .semibold)
    blur.contentView.addSubview(text)
    return KitLayoutView([backdrop, blur]) { host in
      backdrop.frame = host.bounds
      blur.frame = host.bounds.insetBy(dx: 0, dy: 20).offsetBy(dx: 0, dy: 20)
      text.frame = CGRect(x: 10, y: 8, width: 120, height: 20)
    }
  }

  static var blurScreen: CoverageScreen {
    let styles: [(UIBlurEffect.Style, String)] = [
      (.systemUltraThinMaterial, "systemUltraThinMaterial"), (.systemThinMaterial, "systemThinMaterial"),
      (.systemMaterial, "systemMaterial"), (.systemThickMaterial, "systemThickMaterial"),
      (.systemChromeMaterial, "systemChromeMaterial"), (.systemMaterialDark, "systemMaterialDark"),
      (.systemUltraThinMaterialDark, "systemUltraThinMaterialDark"), (.systemMaterialLight, "systemMaterialLight"),
      (.regular, "regular"), (.prominent, "prominent"), (.light, "light"), (.dark, "dark"),
    ]
    return CoverageScreen(id: "uikit.graphics.blur", components: ["UIVisualEffectView", "UIBlurEffect"]) {
      SampleGridViewController("UIVisualEffectView + UIBlurEffect", styles.enumerated().map { index, entry in
        let id = index == 0 ? "UIVisualEffectView#\(entry.1)" : "UIBlurEffect#\(entry.1)"
        return Sample(id: id, caption: entry.1, height: 100, marksView: false) { blurTile(entry.0, id) }
      })
    }
  }

  static func vibrancyTile(_ style: UIVibrancyEffectStyle, _ id: String, text: String, symbol: Bool = false) -> UIView {
    let backdrop = UIKitKit.photoBackdrop()
    let blurEffect = UIBlurEffect(style: .systemMaterial)
    let blur = UIVisualEffectView(effect: blurEffect)
    let vibrancy = UIVisualEffectView(effect: UIVibrancyEffect(blurEffect: blurEffect, style: style))
    vibrancy.coverage(id)
    blur.contentView.addSubview(vibrancy)
    let content: UIView
    if style == .fill || style == .separator {
      content = UIView(); content.backgroundColor = .white
    } else if symbol {
      let image = UIImageView(image: UIImage(systemName: "speaker.wave.3.fill")); image.contentMode = .scaleAspectFit; content = image
    } else {
      content = UIKitKit.label(text, size: 20, weight: .bold)
    }
    vibrancy.contentView.addSubview(content)
    return KitLayoutView([backdrop, blur]) { host in
      backdrop.frame = host.bounds
      blur.frame = host.bounds.insetBy(dx: 0, dy: 15).offsetBy(dx: 0, dy: 15)
      vibrancy.frame = blur.bounds
      content.frame = style == .separator ? CGRect(x: 10, y: 40, width: vibrancy.bounds.width - 20, height: 2)
        : style == .fill ? vibrancy.bounds.insetBy(dx: 20, dy: 20) : vibrancy.bounds.insetBy(dx: 12, dy: 12)
    }
  }

  static var vibrancyScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.vibrancy", components: ["UIVibrancyEffect", "UIVisualEffect"], states: [
      CoverageState("initial"),
      CoverageState("effect-animating", hold: 5) { controller in
        guard let effectView = controller.sampleView("UIVisualEffect#animating") as? UIVisualEffectView else { return }
        effectView.effect = nil
        UIView.animate(withDuration: 1.2, delay: 0, options: [.repeat, .autoreverse]) {
          effectView.effect = UIBlurEffect(style: .systemThickMaterial)
        }
      },
    ]) {
      SampleGridViewController("UIVibrancyEffect / UIVisualEffect", [
        Sample(id: "UIVibrancyEffect#label", caption: "style label", height: 90, marksView: false) { vibrancyTile(.label, "UIVibrancyEffect#label", text: "Label") },
        Sample(id: "UIVibrancyEffect#secondaryLabel", caption: "style secondaryLabel", height: 90, marksView: false) {
          vibrancyTile(.secondaryLabel, "UIVibrancyEffect#secondaryLabel", text: "Secondary")
        },
        Sample(id: "UIVibrancyEffect#tertiaryLabel", caption: "style tertiaryLabel", height: 90, marksView: false) {
          vibrancyTile(.tertiaryLabel, "UIVibrancyEffect#tertiaryLabel", text: "Tertiary")
        },
        Sample(id: "UIVibrancyEffect#fill", caption: "style fill", height: 90, marksView: false) { vibrancyTile(.fill, "UIVibrancyEffect#fill", text: "") },
        Sample(id: "UIVibrancyEffect#separator", caption: "style separator", height: 90, marksView: false) { vibrancyTile(.separator, "UIVibrancyEffect#separator", text: "") },
        Sample(id: "UIVibrancyEffect#symbol", caption: "label style, SF Symbol", height: 90, marksView: false) {
          vibrancyTile(.label, "UIVibrancyEffect#symbol", text: "", symbol: true)
        },
        Sample(id: "UIVisualEffect#nil", caption: "effect nil (transparent)", height: 90, marksView: false) {
          let backdrop = UIKitKit.photoBackdrop()
          let effectView = UIVisualEffectView(effect: nil).coverage("UIVisualEffect#nil")
          return KitLayoutView([backdrop, effectView]) { host in backdrop.frame = host.bounds; effectView.frame = host.bounds.insetBy(dx: 20, dy: 20) }
        },
        Sample(id: "UIVisualEffect#partial", caption: "animator paused at 0.3 (partial blur)", height: 90, marksView: false) {
          let backdrop = UIKitKit.photoBackdrop()
          let effectView = UIVisualEffectView(effect: nil).coverage("UIVisualEffect#partial")
          let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { effectView.effect = UIBlurEffect(style: .regular) }
          animator.fractionComplete = 0.3
          animator.pausesOnCompletion = true
          objc_setAssociatedObject(effectView, "animator", animator, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
          return KitLayoutView([backdrop, effectView]) { host in backdrop.frame = host.bounds; effectView.frame = host.bounds }
        },
        Sample(id: "UIVisualEffect#animating", caption: "effect nil ⇄ thick material", width: .full, height: 90, marksView: false) {
          let backdrop = UIKitKit.photoBackdrop()
          let effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial)).coverage("UIVisualEffect#animating").tagged("UIVisualEffect#animating")
          return KitLayoutView([backdrop, effectView]) { host in backdrop.frame = host.bounds; effectView.frame = host.bounds.insetBy(dx: 40, dy: 10) }
        },
      ])
    }
  }

  static func glassTile(_ id: String, configure: (UIVisualEffectView) -> Void) -> UIView {
    let backdrop = UIKitKit.photoBackdrop()
    let glass = UIVisualEffectView()
    configure(glass)
    glass.coverage(id)
    return KitLayoutView([backdrop, glass]) { host in
      backdrop.frame = host.bounds
      glass.frame = host.bounds.insetBy(dx: 22, dy: 22)
    }
  }

  static var glassScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.glass", components: ["UIGlassEffect", "UIGlassContainerEffect"], states: [
      CoverageState("initial"),
      CoverageState("merging", hold: 5) { controller in
        guard let container = controller.sampleView("UIGlassContainerEffect#merge") as? UIVisualEffectView else { return }
        let shapes = container.contentView.subviews
        guard shapes.count == 2 else { return }
        UIView.animate(withDuration: 1.5, delay: 0, options: [.repeat, .autoreverse]) {
          shapes[0].center.x += 40
          shapes[1].center.x -= 40
        }
      },
    ]) {
      SampleGridViewController("UIGlassEffect (Liquid Glass)", [
        Sample(id: "UIGlassEffect#regular", caption: "regular", marksView: false) {
          glassTile("UIGlassEffect#regular") { $0.effect = UIGlassEffect(style: .regular); $0.cornerConfiguration = .corners(radius: 20) }
        },
        Sample(id: "UIGlassEffect#clear", caption: "clear", marksView: false) {
          glassTile("UIGlassEffect#clear") { $0.effect = UIGlassEffect(style: .clear); $0.cornerConfiguration = .corners(radius: 20) }
        },
        Sample(id: "UIGlassEffect#tinted", caption: "tintColor orange", marksView: false) {
          glassTile("UIGlassEffect#tinted") {
            let effect = UIGlassEffect(style: .regular); effect.tintColor = .systemOrange.withAlphaComponent(0.6)
            $0.effect = effect; $0.cornerConfiguration = .capsule()
          }
        },
        Sample(id: "UIGlassEffect#interactive", caption: "isInteractive, capsule", marksView: false) {
          glassTile("UIGlassEffect#interactive") {
            let effect = UIGlassEffect(style: .regular); effect.isInteractive = true
            $0.effect = effect; $0.cornerConfiguration = .capsule()
          }
        },
        Sample(id: "UIGlassEffect#content", caption: "label + symbol in contentView", marksView: false) {
          glassTile("UIGlassEffect#content") { glass in
            glass.effect = UIGlassEffect(style: .regular); glass.cornerConfiguration = .corners(radius: 16)
            let stack = UIStackView(arrangedSubviews: [UIImageView(image: UIImage(systemName: "play.fill")), UIKitKit.label("Play", weight: .semibold)])
            stack.spacing = 6; stack.alignment = .center
            stack.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView.addSubview(stack)
            NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: glass.contentView.centerXAnchor),
                                         stack.centerYAnchor.constraint(equalTo: glass.contentView.centerYAnchor)])
          }
        },
        Sample(id: "UIGlassEffect#dark", caption: "regular in dark style", marksView: false) {
          let tile = glassTile("UIGlassEffect#dark") { $0.effect = UIGlassEffect(style: .regular); $0.cornerConfiguration = .corners(radius: 20) }
          tile.overrideUserInterfaceStyle = .dark
          return tile
        },
        Sample(id: "UIGlassContainerEffect#merge", caption: "container spacing 30: two shapes merging", width: .full, height: 150, marksView: false) {
          let backdrop = UIKitKit.photoBackdrop()
          let containerEffect = UIGlassContainerEffect(); containerEffect.spacing = 30
          let container = UIVisualEffectView(effect: containerEffect).coverage("UIGlassContainerEffect#merge").tagged("UIGlassContainerEffect#merge")
          let left = UIVisualEffectView(effect: UIGlassEffect(style: .regular)), right = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
          left.cornerConfiguration = .capsule(); right.cornerConfiguration = .capsule()
          container.contentView.addSubview(left); container.contentView.addSubview(right)
          var placed = false
          return KitLayoutView([backdrop, container]) { host in
            backdrop.frame = host.bounds; container.frame = host.bounds
            guard !placed else { return }
            placed = true
            left.frame = CGRect(x: host.bounds.midX - 130, y: host.bounds.midY - 30, width: 110, height: 60)
            right.frame = CGRect(x: host.bounds.midX + 10, y: host.bounds.midY - 30, width: 110, height: 60)
          }
        },
        Sample(id: "UIGlassContainerEffect#row", caption: "container: toolbar-like row of 3 circles", width: .full, height: 100, marksView: false) {
          let backdrop = UIKitKit.photoBackdrop()
          let containerEffect = UIGlassContainerEffect(); containerEffect.spacing = 8
          let container = UIVisualEffectView(effect: containerEffect).coverage("UIGlassContainerEffect#row")
          let circles = ["heart", "square.and.arrow.up", "ellipsis"].map { symbol -> UIVisualEffectView in
            let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            glass.cornerConfiguration = .capsule()
            let image = UIImageView(image: UIImage(systemName: symbol)); image.contentMode = .center; image.tintColor = .label
            image.frame = CGRect(x: 0, y: 0, width: 52, height: 52)
            glass.contentView.addSubview(image)
            container.contentView.addSubview(glass)
            return glass
          }
          return KitLayoutView([backdrop, container]) { host in
            backdrop.frame = host.bounds; container.frame = host.bounds
            for (index, glass) in circles.enumerated() {
              glass.frame = CGRect(x: host.bounds.midX - 90 + CGFloat(index) * 62, y: host.bounds.midY - 26, width: 52, height: 52)
            }
          }
        },
      ])
    }
  }

  static func cornerTile(_ configure: @escaping (UIView) -> Void) -> UIView {
    let view = UIView()
    view.backgroundColor = .systemBlue
    configure(view)
    return view
  }

  static var cornerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.corner-configuration", components: ["UICornerConfiguration"]) {
      SampleGridViewController("UICornerConfiguration", [
        Sample(id: "UICornerConfiguration#corners", caption: ".corners(radius: 24)") { cornerTile { $0.cornerConfiguration = .corners(radius: 24) } },
        Sample(id: "UICornerConfiguration#capsule", caption: ".capsule()") { cornerTile { $0.cornerConfiguration = .capsule(); $0.backgroundColor = .systemGreen } },
        Sample(id: "UICornerConfiguration#uniformTop", caption: ".uniformTopRadius(30)") {
          cornerTile { $0.cornerConfiguration = .uniformTopRadius(30, bottomLeftRadius: 0, bottomRightRadius: 0); $0.backgroundColor = .systemOrange }
        },
        Sample(id: "UICornerConfiguration#mixed", caption: "per-corner radii 0/12/24/40") {
          cornerTile { $0.cornerConfiguration = .corners(topLeftRadius: 0, topRightRadius: 12, bottomLeftRadius: 24, bottomRightRadius: 40); $0.backgroundColor = .systemPurple }
        },
        Sample(id: "UICornerConfiguration#concentric", caption: "containerConcentric inside r 32") {
          let inner = UIView(); inner.backgroundColor = .systemYellow
          inner.cornerConfiguration = .uniformCorners(radius: .containerConcentric(minimum: 6))
          let outer = KitLayoutView([inner]) { host in inner.frame = host.bounds.insetBy(dx: 10, dy: 10) }
          outer.backgroundColor = .systemIndigo
          outer.cornerConfiguration = .corners(radius: 32)
          return outer
        },
        Sample(id: "UICornerConfiguration#capsule-max", caption: ".capsule(maximumRadius: 16)") {
          cornerTile { $0.cornerConfiguration = .capsule(maximumRadius: 16); $0.backgroundColor = .systemPink }
        },
      ])
    }
  }

  static var edgeScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.background-extension", components: ["UIBackgroundExtensionView", "UIScrollEdgeEffect"]) {
      KitFreeViewController("UIBackgroundExtensionView / UIScrollEdgeEffect", build: { controller in
        let extensionView = UIBackgroundExtensionView()
        extensionView.contentView = UIKitKit.photoBackdrop()
        extensionView.coverage("UIBackgroundExtensionView#under-status-bar").tagged("extension")
        controller.view.insertSubview(extensionView, at: 0)
        for (style, name) in [(UIScrollEdgeEffect.Style.soft, "soft"), (.hard, "hard")] {
          let scroll = UIScrollView().tagged("scroll-\(name)")
          let stripes = UIKitKit.stripes(20, height: 44, title: name.capitalized)
          scroll.addSubview(stripes)
          scroll.topEdgeEffect.style = style
          scroll.contentInset.top = 44
          let header = UIKitKit.label("  Header (\(name))", weight: .semibold).tagged("header-\(name)")
          let interaction = UIScrollEdgeElementContainerInteraction()
          interaction.scrollView = scroll
          interaction.edge = .top
          header.addInteraction(interaction)
          scroll.coverage("UIScrollEdgeEffect#\(name)")
          controller.view.addSubview(scroll)
          controller.view.addSubview(header)
          controller.retained.append(interaction)
        }
      }, place: { controller, content in
        let view = controller.view!
        controller.sampleView("extension")?.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: content.minY + 200)
        for (index, name) in ["soft", "hard"].enumerated() {
          let width = (content.width - 16) / 2
          let frame = CGRect(x: content.minX + CGFloat(index) * (width + 16), y: content.minY + 230, width: width, height: 400)
          guard let scroll = controller.sampleView("scroll-\(name)") as? UIScrollView else { continue }
          let needsOffset = scroll.frame != frame
          scroll.frame = frame
          scroll.subviews.first { $0 is UIStackView }?.frame = CGRect(x: 0, y: 0, width: width, height: 20 * 45)
          scroll.contentSize = CGSize(width: width, height: 20 * 45)
          if needsOffset { scroll.contentOffset = CGPoint(x: 0, y: 70) }
          controller.sampleView("header-\(name)")?.frame = CGRect(x: frame.minX, y: frame.minY, width: width, height: 44)
        }
      })
    }
  }

  static var animationScreen: CoverageScreen {
    CoverageScreen(id: "uikit.graphics.animation",
                   components: ["UIView.animate", "UIViewPropertyAnimator", "CABasicAnimation", "CAKeyframeAnimation", "CASpringAnimation", "UIView.transition"],
                   states: [
      CoverageState("initial"),
      CoverageState("running", hold: 5) { controller in
        if let box = controller.sampleView("UIView.animate#slide")?.subviews.first {
          UIView.animate(withDuration: 1, delay: 0, options: [.repeat, .autoreverse, .curveEaseInOut]) {
            box.transform = CGAffineTransform(translationX: 110, y: 0)
            box.backgroundColor = .systemPink
          }
        }
        if let box = controller.sampleView("UIViewPropertyAnimator#fade")?.subviews.first {
          func cycle(_ visible: Bool) {
            let animator = UIViewPropertyAnimator(duration: 0.9, dampingRatio: 0.6) {
              box.alpha = visible ? 1 : 0.15
              box.transform = visible ? .identity : CGAffineTransform(scaleX: 0.5, y: 0.5)
            }
            animator.addCompletion { _ in if box.window != nil { cycle(!visible) } }
            animator.startAnimation()
          }
          cycle(false)
        }
        if let layer = controller.sampleView("CABasicAnimation#rotate")?.layer.sublayers?.first {
          let spin = CABasicAnimation(keyPath: "transform.rotation.z")
          spin.fromValue = 0; spin.toValue = 2 * Double.pi; spin.duration = 2; spin.repeatCount = .infinity
          layer.add(spin, forKey: "spin")
        }
        if let host = controller.sampleView("CAKeyframeAnimation#path"), let dot = host.layer.sublayers?.last {
          let orbit = CAKeyframeAnimation(keyPath: "position")
          orbit.path = UIBezierPath(ovalIn: host.bounds.insetBy(dx: 30, dy: 20)).cgPath
          orbit.duration = 2.5; orbit.repeatCount = .infinity; orbit.calculationMode = .paced
          dot.add(orbit, forKey: "orbit")
          let colors = CAKeyframeAnimation(keyPath: "backgroundColor")
          colors.values = [UIColor.systemRed, .systemYellow, .systemGreen, .systemRed].map(\.cgColor)
          colors.duration = 2.5; colors.repeatCount = .infinity
          dot.add(colors, forKey: "colors")
        }
        if let layer = controller.sampleView("CASpringAnimation#scale")?.layer.sublayers?.first {
          let spring = CASpringAnimation(keyPath: "transform.scale")
          spring.fromValue = 0.4; spring.toValue = 1; spring.damping = 5; spring.stiffness = 120; spring.mass = 1
          spring.duration = spring.settlingDuration; spring.repeatCount = .infinity
          layer.add(spring, forKey: "spring")
        }
      },
      CoverageState("transition", hold: 5) { controller in
        guard let host = controller.sampleView("UIView.transition#flip") else { return }
        func flip(_ count: Int) {
          guard count > 0, host.window != nil else { return }
          UIView.transition(with: host, duration: 0.8, options: [.transitionFlipFromLeft]) {
            host.subviews.forEach { $0.isHidden.toggle() }
          } completion: { _ in UIKitKit.after(0.4) { flip(count - 1) } }
        }
        flip(4)
        if let cross = controller.sampleView("UIView.transition#crossDissolve") as? UIImageView {
          UIView.transition(with: cross, duration: 1.5, options: [.transitionCrossDissolve, .repeat, .autoreverse]) {
            cross.image = UIImage(systemName: "moon.stars.fill")
          }
        }
      },
    ]) {
      SampleGridViewController("Animations (static until Next)", [
        Sample(id: "UIView.animate#slide", caption: "UIView.animate repeat/autoreverse") {
          let box = UIView(); box.backgroundColor = .systemBlue; box.layer.cornerRadius = 8
          return KitLayoutView([box]) { host in if box.transform == .identity { box.frame = CGRect(x: 10, y: host.bounds.midY - 25, width: 50, height: 50) } }
            .tagged("UIView.animate#slide")
        },
        Sample(id: "UIViewPropertyAnimator#fade", caption: "UIViewPropertyAnimator spring fade") {
          let box = UIView(); box.backgroundColor = .systemGreen; box.layer.cornerRadius = 25
          return KitLayoutView([box]) { host in box.bounds = CGRect(x: 0, y: 0, width: 80, height: 80); box.center = CGPoint(x: host.bounds.midX, y: host.bounds.midY) }
            .tagged("UIViewPropertyAnimator#fade")
        },
        Sample(id: "CABasicAnimation#rotate", caption: "CABasicAnimation rotation") {
          let layer = CALayer(); layer.backgroundColor = UIColor.systemOrange.cgColor; layer.cornerRadius = 6
          return KitLayerHostView([layer]) { host in layer.bounds = CGRect(x: 0, y: 0, width: 70, height: 70); layer.position = CGPoint(x: host.bounds.midX, y: host.bounds.midY) }
            .tagged("CABasicAnimation#rotate")
        },
        Sample(id: "CAKeyframeAnimation#path", caption: "CAKeyframeAnimation along path") {
          let track = CAShapeLayer(), dot = CALayer()
          dot.backgroundColor = UIColor.systemRed.cgColor; dot.cornerRadius = 10
          return KitLayerHostView([track, dot]) { host in
            track.frame = host.bounds; track.path = UIBezierPath(ovalIn: host.bounds.insetBy(dx: 30, dy: 20)).cgPath
            track.fillColor = nil; track.strokeColor = UIColor.separator.cgColor; track.lineWidth = 1
            dot.bounds = CGRect(x: 0, y: 0, width: 20, height: 20); dot.position = CGPoint(x: host.bounds.maxX - 30, y: host.bounds.midY)
          }.tagged("CAKeyframeAnimation#path")
        },
        Sample(id: "CASpringAnimation#scale", caption: "CASpringAnimation scale") {
          let layer = CALayer(); layer.backgroundColor = UIColor.systemPurple.cgColor; layer.cornerRadius = 35
          return KitLayerHostView([layer]) { host in layer.bounds = CGRect(x: 0, y: 0, width: 70, height: 70); layer.position = CGPoint(x: host.bounds.midX, y: host.bounds.midY) }
            .tagged("CASpringAnimation#scale")
        },
        Sample(id: "UIView.transition#flip", caption: "UIView.transition flipFromLeft") {
          let front = UIKitKit.label("Front", size: 22, weight: .bold, color: .white, align: .center)
          front.backgroundColor = .systemTeal
          let back = UIKitKit.label("Back", size: 22, weight: .bold, color: .white, align: .center)
          back.backgroundColor = .systemIndigo; back.isHidden = true
          return KitLayoutView([front, back]) { host in front.frame = host.bounds; back.frame = host.bounds }.tagged("UIView.transition#flip")
        },
        Sample(id: "UIView.transition#crossDissolve", caption: "UIView.transition crossDissolve") {
          let image = UIImageView(image: UIImage(systemName: "sun.max.fill"))
          image.contentMode = .scaleAspectFit; image.tintColor = .systemYellow
          return image.tagged("UIView.transition#crossDissolve")
        },
      ])
    }
  }
}

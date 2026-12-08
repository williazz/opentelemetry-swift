/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import UIKit
  import XCTest

  /// Stands in for react-native-svg's canvas, which draws its node subviews into its own backing store.
  @objc(RNSVGSvgView)
  private final class SvgCanvas: UIView {}

  @objc(RNSVGGroup)
  private final class SvgGroup: UIView {
    @objc var opacity: CGFloat = 1
    @objc var display: String?
  }

  /// Stands in for react-native-svg's solid brush, whose colour getter returns a +1 colour.
  private final class SvgBrush: NSObject {
    let color: UIColor
    init(_ color: UIColor) { self.color = color }

    @objc(getColorWithOpacity:)
    func color(withOpacity opacity: CGFloat) -> CGColor {
      let color = color.withAlphaComponent(opacity).cgColor
      _ = Unmanaged.passRetained(color)
      return color
    }
  }

  /// Stands in for a react-native-svg shape after it drew: its path in its own space and the
  /// transform it drew it with into the canvas.
  @objc(RNSVGPath)
  private final class SvgPath: UIView {
    @objc var path: CGPath?
    @objc var ctm: CGAffineTransform = .identity
    @objc var opacity: CGFloat = 1
    @objc var display: String?
    @objc var fill: SvgBrush?
    @objc var fillOpacity: CGFloat = 1
    @objc var fillRule: Int32 = 1
    @objc var stroke: SvgBrush?
    @objc var strokeOpacity: CGFloat = 1
    @objc var strokeWidth: NSNumber? = 1

    @objc(relativeOnOther:)
    func relative(onOther length: NSObject) -> CGFloat {
      CGFloat((length as? NSNumber)?.doubleValue ?? 0)
    }
  }

  final class ReactNativeSvgTests: XCTestCase {
    @MainActor
    private func capture(_ canvas: UIView) -> [Wireframe] {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      window.addSubview(canvas)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })
      return source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)
    }

    @MainActor
    func testSvgShapesAreSentAsPathsWhereTheCanvasDrewThem() throws {
      let canvas = SvgCanvas(frame: CGRect(x: 20, y: 40, width: 100, height: 100))
      let group = SvgGroup(frame: canvas.bounds)
      group.opacity = 0.5
      let square = SvgPath(frame: canvas.bounds)
      square.path = CGPath(rect: CGRect(x: 10, y: 10, width: 20, height: 20), transform: nil)
      square.ctm = CGAffineTransform(scaleX: 2, y: 2)
      square.fill = SvgBrush(.red)
      square.fillOpacity = 0.5
      group.addSubview(square)
      canvas.addSubview(group)

      let shapes = capture(canvas).filter { $0.path != nil }

      let shape = try XCTUnwrap(shapes.first)
      XCTAssertEqual(shapes.count, 1)
      XCTAssertEqual(shape.frame, ReplayRect(x: 40, y: 60, width: 40, height: 40))
      XCTAssertEqual(shape.path?.d, "M0 0L40 0L40 40L0 40Z")
      XCTAssertEqual(shape.path?.fill, ReplayColor(normalizedRed: 1, green: 0, blue: 0, alpha: 0.5))
      XCTAssertNil(shape.path?.stroke)
      XCTAssertEqual(shape.opacity, 0.5)
      XCTAssertEqual(shape.clip, ReplayRect(x: 20, y: 40, width: 100, height: 100))
    }

    @MainActor
    func testAStrokedSvgShapeSendsItsWidthInCanvasPointsAndItsBoxIncludesTheStroke() throws {
      let canvas = SvgCanvas(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
      let ring = SvgPath(frame: canvas.bounds)
      ring.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 50, height: 50), transform: nil)
      ring.ctm = CGAffineTransform(translationX: 10, y: 10).scaledBy(x: 2, y: 2)
      ring.stroke = SvgBrush(.blue)
      ring.strokeWidth = 4
      ring.fillRule = 0
      canvas.addSubview(ring)

      let shape = try XCTUnwrap(capture(canvas).first { $0.path != nil })

      XCTAssertEqual(shape.path?.lineWidth, 8)
      XCTAssertEqual(shape.frame, ReplayRect(x: 6, y: 6, width: 108, height: 108))
      XCTAssertEqual(shape.path?.stroke, ReplayColor(red: 0, green: 0, blue: 255))
      XCTAssertNil(shape.path?.fill)
      XCTAssertEqual(shape.path?.evenOdd, true)
    }

    @MainActor
    func testHiddenAndUnpaintedSvgNodesSendNothing() {
      let canvas = SvgCanvas(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
      let hiddenGroup = SvgGroup(frame: canvas.bounds)
      hiddenGroup.display = "none"
      let inHidden = SvgPath(frame: canvas.bounds)
      inHidden.path = CGPath(rect: CGRect(x: 0, y: 0, width: 10, height: 10), transform: nil)
      inHidden.fill = SvgBrush(.red)
      hiddenGroup.addSubview(inHidden)
      let unpainted = SvgPath(frame: canvas.bounds)
      unpainted.path = CGPath(rect: CGRect(x: 0, y: 0, width: 10, height: 10), transform: nil)
      let notDrawnYet = SvgPath(frame: canvas.bounds)
      notDrawnYet.fill = SvgBrush(.red)
      canvas.addSubview(hiddenGroup)
      canvas.addSubview(unpainted)
      canvas.addSubview(notDrawnYet)

      XCTAssertTrue(capture(canvas).allSatisfy { $0.path == nil })
    }
  }
#endif

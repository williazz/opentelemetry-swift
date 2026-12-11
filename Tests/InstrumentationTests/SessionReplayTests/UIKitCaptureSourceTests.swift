/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import UIKit
  import XCTest

  private final class Sketch: UIView {
    override func draw(_ rect: CGRect) {
      UIColor.systemPink.setFill()
      UIBezierPath(ovalIn: bounds).fill()
    }
  }

  /// Stands in for .NET MAUI's window overlay canvas, a transparent full-window graphics view MAUI puts above every
  /// window's content to draw diagnostics adorners.
  @objc(Microsoft_Maui_WindowOverlay_OverlayGraphicsView)
  private final class MauiWindowOverlayCanvas: UIView {
    override func draw(_ rect: CGRect) {}
  }

  final class UIKitCaptureSourceTests: XCTestCase {
    @MainActor
    func testMauisWindowOverlayIsNotAPlaceholderOverTheApp() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let chart = Sketch(frame: CGRect(x: 20, y: 100, width: 80, height: 60))
      chart.backgroundColor = .clear
      window.addSubview(chart)
      let overlay = MauiWindowOverlayCanvas(frame: window.bounds)
      overlay.backgroundColor = UIColor(white: 1, alpha: 0)
      overlay.isUserInteractionEnabled = false
      window.addSubview(overlay)
      chart.layer.displayIfNeeded()
      overlay.layer.displayIfNeeded()
      XCTAssertNotNil(overlay.layer.contents)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let drawn = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)
        .filter { $0.label == "drawn" }

      XCTAssertEqual(drawn.map(\.frame.y), [100])
    }

    @MainActor
    func testDrawnContentSendsOnlyAppSuppliedImagesAndOnlyWhenImagesAre() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let sketch = Sketch(frame: CGRect(x: 20, y: 100, width: 80, height: 60))
      sketch.backgroundColor = .yellow
      window.addSubview(sketch)
      sketch.layer.displayIfNeeded()
      let photo = CALayer()
      photo.frame = CGRect(x: 20, y: 300, width: 40, height: 40)
      photo.contents = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
      }.cgImage
      window.layer.addSublayer(photo)
      let backed = UIView(frame: CGRect(x: 20, y: 500, width: 40, height: 40))
      backed.layer.contents = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
        UIColor.blue.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
      }.cgImage
      window.addSubview(backed)

      for images in [ReplayPrivacy.ImageCapture.content, .placeholder] {
        let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none, images: images)),
                                        touches: { _ in }, clicks: { _ in })
        let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
        var wireframes = capture.wireframes
        let resources = capture.finish?(&wireframes) ?? []

        let drawn = wireframes.map(\.wireframe).filter { $0.kind == .image && $0.label == "drawn" }
        XCTAssertEqual(drawn.map(\.frame.y).sorted(), [100, 300, 500])
        let painted = try XCTUnwrap(drawn.first { $0.frame.y == 100 })
        XCTAssertNil(painted.imageId)
        XCTAssertEqual(painted.background, ReplayColor(red: 255, green: 255, blue: 0))
        if images == .content {
          XCTAssertEqual(drawn.compactMap(\.imageId).count, 2)
          XCTAssertEqual(resources.count, 2)
        } else {
          XCTAssertTrue(drawn.allSatisfy { $0.imageId == nil })
          XCTAssertNil(capture.finish)
        }
      }
    }

    @MainActor
    func testAViewThatPaintsItselfIsNeverRasterisedUnderAnyPrivacy() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let sketch = Sketch(frame: CGRect(x: 20, y: 100, width: 80, height: 60))
      sketch.backgroundColor = .clear
      window.addSubview(sketch)
      sketch.layer.displayIfNeeded()
      let photo = CALayer()
      photo.frame = CGRect(x: 20, y: 300, width: 40, height: 40)
      let pixel = UIGraphicsImageRendererFormat()
      pixel.scale = 1
      photo.contents = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: pixel).image { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
      }.cgImage
      window.layer.addSublayer(photo)
      let imaged = Sketch(frame: CGRect(x: 20, y: 500, width: 80, height: 60))
      window.addSubview(imaged)
      imaged.layer.contents = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 60), format: pixel).image { context in
        UIColor.green.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
      }.cgImage

      for text in [ReplayPrivacy.TextMasking.none, .all] {
        for images in [ReplayPrivacy.ImageCapture.content, .placeholder] {
          let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: text, images: images)),
                                          touches: { _ in }, clicks: { _ in })
          var resources: [ReplayResource] = []
          var wireframes: [Wireframe] = []
          for _ in 0 ..< 3 {
            let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
            var captured = capture.wireframes
            resources += capture.finish?(&captured) ?? []
            wireframes = captured.map(\.wireframe)
          }

          let painted = try XCTUnwrap(wireframes.first { $0.label == "drawn" && $0.frame.y == 100 })
          XCTAssertNil(painted.imageId, "\(text) \(images)")
          let paintedOverImage = try XCTUnwrap(wireframes.first { $0.label == "drawn" && $0.frame.y == 500 })
          XCTAssertNil(paintedOverImage.imageId, "\(text) \(images)")
          XCTAssertTrue(resources.allSatisfy { $0.width == 4 && $0.height == 4 }, "\(text) \(images)")
        }
      }
    }

    @MainActor
    func testABlurIsCapturedInItsMaterialsOwnFill() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.backgroundColor = .white
      window.isHidden = false
      defer { window.isHidden = true }
      let styles: [UIBlurEffect.Style] = [.systemThickMaterial, .systemMaterialDark, .dark]
      for (index, style) in styles.enumerated() {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: style))
        blur.frame = CGRect(x: 20, y: 100 + CGFloat(index) * 100, width: 200, height: 60)
        window.addSubview(blur)
      }
      let vibrancy = UIVisualEffectView(effect: UIVibrancyEffect(blurEffect: UIBlurEffect(style: .systemMaterial)))
      vibrancy.frame = CGRect(x: 20, y: 500, width: 200, height: 60)
      window.addSubview(vibrancy)
      window.layoutIfNeeded()
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let shapes = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)
        .filter { $0.kind == .shape && $0.background != nil }

      let light = try XCTUnwrap(shapes.first { $0.frame.y == 100 }?.background)
      XCTAssertGreaterThan(light.red, 220)
      XCTAssertGreaterThan(light.alpha, 200)
      let dark = try XCTUnwrap(shapes.first { $0.frame.y == 200 }?.background)
      XCTAssertLessThan(dark.red, 80)
      XCTAssertGreaterThan(dark.alpha, 150)
      let legacy = try XCTUnwrap(shapes.first { $0.frame.y == 300 }?.background)
      XCTAssertLessThan(legacy.red, 80)
      XCTAssertFalse(shapes.contains { $0.frame.y == 500 })
    }

    @MainActor
    func testAMaterialCurveBecomesAFlatFillAtItsAlpha() throws {
      let backdrop = try XCTUnwrap((NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init())
      let curve = try Self.filter("luminanceCurveMap")
      curve.setValue([0.45, 0.55, 0.65, 0.68], forKey: "inputValues")
      curve.setValue(0.5, forKey: "inputAmount")
      let brightness = try Self.filter("colorBrightness")
      brightness.setValue(0.12, forKey: "inputAmount")
      backdrop.filters = [curve, brightness]

      let fill = try XCTUnwrap(UIKitCaptureSource.materialFill(of: backdrop))

      XCTAssertEqual(fill, ReplayColor(red: 229, green: 229, blue: 229, alpha: 98))
    }

    @MainActor
    func testAVibrantFillRecoloursTheBackgroundItSitsOn() throws {
      let button = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 48))
      button.backgroundColor = .white
      let matrix = try Self.filter("vibrantColorMatrix")
      var m: [Float] = [1, 0, 0, 0, -0.12, 0, 1, 0, 0, -0.12, 0, 0, 1, 0, -0.12, 0, 0, 0, 1, 0]
      let value = m.withUnsafeMutableBytes { NSValue(bytes: $0.baseAddress!, objCType: "{CAColorMatrix=ffffffffffffffffffff}") }
      matrix.setValue(value, forKey: "inputColorMatrix")
      button.layer.filters = [matrix]

      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let fill = try XCTUnwrap(source.vibrantFill(of: button, frame: button.frame))

      XCTAssertEqual(fill, ReplayColor(red: 204, green: 204, blue: 204))
    }

    @MainActor
    func testAVibrantFillAveragesTheColoursUnderItsWholeFrame() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let light = UIView(frame: CGRect(x: 0, y: 0, width: 240, height: 844))
      light.backgroundColor = .white
      let dark = UIView(frame: CGRect(x: 240, y: 0, width: 150, height: 844))
      dark.backgroundColor = .black
      window.addSubview(light)
      window.addSubview(dark)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })
      _ = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      let platter = UIView(frame: CGRect(x: 0, y: 400, width: 360, height: 48))
      let matrix = try Self.filter("vibrantColorMatrix")
      var m: [Float] = [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]
      let value = m.withUnsafeMutableBytes { NSValue(bytes: $0.baseAddress!, objCType: "{CAColorMatrix=ffffffffffffffffffff}") }
      matrix.setValue(value, forKey: "inputColorMatrix")
      platter.layer.filters = [matrix]

      let fill = try XCTUnwrap(source.vibrantFill(of: platter, frame: platter.frame))

      XCTAssertEqual(fill, ReplayColor(red: 170, green: 170, blue: 170))
    }

    @MainActor
    func testGlassAcrossTheWindowsBottomEdgeIsAnEdgeEffectAndDrawsNothing() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let page = UIView(frame: window.bounds)
      page.backgroundColor = .white
      window.addSubview(page)
      for frame in [CGRect(x: 0, y: 760, width: 390, height: 84), CGRect(x: 20, y: 100, width: 200, height: 60)] {
        let backdrop = try XCTUnwrap((NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init())
        backdrop.frame = frame
        backdrop.filters = [try Self.filter("glassBackground")]
        window.layer.addSublayer(backdrop)
      }
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let shapes = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)
        .filter { $0.kind == .shape && $0.background != nil }

      XCTAssertTrue(shapes.contains { $0.frame.y == 100 && $0.frame.width == 200 })
      XCTAssertFalse(shapes.contains { $0.frame.y == 760 })
    }

    @MainActor
    func testDarkGlassVeilsADarkBackgroundLessThanLightGlass() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let sheet = UIView(frame: window.bounds)
      sheet.backgroundColor = UIColor(red: 27 / 255, green: 26 / 255, blue: 29 / 255, alpha: 1)
      window.addSubview(sheet)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })
      _ = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      let button = CGRect(x: 20, y: 80, width: 44, height: 44)

      let dark = source.glassFill(over: button, below: Int.max, dark: true)
      let light = source.glassFill(over: button, below: Int.max, dark: false)

      XCTAssertEqual(dark, ReplayColor(red: 57, green: 56, blue: 59))
      XCTAssertGreaterThan(light.red, dark.red + 20)
    }

    private static func filter(_ name: String) throws -> NSObject {
      let type = try XCTUnwrap(NSClassFromString("CAFilter")) as AnyObject
      return try XCTUnwrap(type.perform(NSSelectorFromString("filterWithName:"), with: name)?.takeUnretainedValue() as? NSObject)
    }

    @MainActor
    func testAShapeMaskClipsTheLayerAndItsSublayersToItsPath() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let photo = UIView(frame: CGRect(x: 40, y: 100, width: 200, height: 120))
      photo.backgroundColor = .orange
      let square = UIView(frame: CGRect(x: 100, y: 10, width: 60, height: 60))
      square.backgroundColor = .red
      photo.addSubview(square)
      let ring = CAShapeLayer()
      let path = UIBezierPath(ovalIn: CGRect(x: 40, y: 0, width: 120, height: 120))
      path.append(UIBezierPath(ovalIn: CGRect(x: 70, y: 30, width: 60, height: 60)))
      ring.path = path.cgPath
      ring.fillRule = .evenOdd
      photo.layer.mask = ring
      window.addSubview(photo)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let shapes = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)
        .filter { $0.frame.y == 100 || $0.frame.y == 110 }

      XCTAssertEqual(shapes.count, 2)
      for shape in shapes {
        let clip = try XCTUnwrap(shape.clipPath)
        XCTAssertEqual(clip.originX, 40)
        XCTAssertEqual(clip.originY, 100)
        XCTAssertTrue(clip.d.hasPrefix("M160 60C"))
        XCTAssertTrue(clip.evenOdd)
      }
    }

    @MainActor
    func testAMaskViewClipsToItsRoundedOutlineAndAPlainOneFoldsIntoTheClipRectangle() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let rounded = UIView(frame: CGRect(x: 40, y: 100, width: 200, height: 120))
      rounded.backgroundColor = .blue
      let outline = UIView(frame: CGRect(x: 20, y: 20, width: 100, height: 80))
      outline.backgroundColor = .black
      outline.layer.cornerRadius = 30
      rounded.mask = outline
      window.addSubview(rounded)
      let plain = UIView(frame: CGRect(x: 40, y: 300, width: 200, height: 120))
      plain.backgroundColor = .green
      let window2 = UIView(frame: CGRect(x: 10, y: 10, width: 50, height: 40))
      window2.backgroundColor = .black
      plain.mask = window2
      window.addSubview(plain)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let wireframes = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)

      let blue = try XCTUnwrap(wireframes.first { $0.frame.y == 100 })
      let clip = try XCTUnwrap(blue.clipPath)
      XCTAssertEqual(clip.originX, 60)
      XCTAssertEqual(clip.originY, 120)
      XCTAssertFalse(clip.evenOdd)
      let green = try XCTUnwrap(wireframes.first { $0.frame.y == 300 })
      XCTAssertNil(green.clipPath)
      XCTAssertEqual(green.clip, ReplayRect(x: 50, y: 310, width: 50, height: 40))
    }

    @MainActor
    func testAMaskPathPastTheElementCapSendsNoClip() {
      let layer = CALayer()
      layer.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
      let mask = CAShapeLayer()
      let path = CGMutablePath()
      path.move(to: .zero)
      for step in 1 ... ReplayPath.maximumElements { path.addLine(to: CGPoint(x: Double(step % 100), y: Double(step % 7))) }
      mask.path = path

      XCTAssertNil(UIKitCaptureSource.maskClip(of: mask, layer: layer, frame: layer.frame))
    }

    @MainActor
    func testALayerAsLargeAsTheInfiniteRectIsSkippedButItsSublayersAreNot() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let unbounded = CALayer()
      unbounded.bounds = .infinite
      unbounded.backgroundColor = UIColor.gray.cgColor
      let card = CALayer()
      card.frame = CGRect(x: 20, y: 100, width: 200, height: 80)
      card.backgroundColor = UIColor.red.cgColor
      unbounded.addSublayer(card)
      window.layer.addSublayer(unbounded)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let frames = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe.frame)

      XCTAssertTrue(frames.allSatisfy { abs($0.x) < 1e7 && abs($0.y) < 1e7 && $0.width < 1e7 && $0.height < 1e7 })
      XCTAssertTrue(frames.contains { $0.width == 200 && $0.height == 80 })
    }

    @MainActor
    func testAShapeLayerSendsItsPathFromTheFrameOrigin() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let wave = CAShapeLayer()
      wave.frame = CGRect(x: 20, y: 100, width: 100, height: 40)
      let path = CGMutablePath()
      path.move(to: CGPoint(x: 0, y: 20))
      path.addQuadCurve(to: CGPoint(x: 100, y: 20.3), control: CGPoint(x: 50, y: -20))
      wave.path = path
      wave.fillColor = nil
      wave.strokeColor = UIColor.blue.cgColor
      wave.lineWidth = 3
      wave.lineDashPattern = [4, 2]
      let loose = CAShapeLayer()
      loose.position = CGPoint(x: 0, y: 300)
      loose.path = CGPath(rect: CGRect(x: 10, y: 10, width: 30, height: 20), transform: nil)
      loose.fillColor = UIColor.red.cgColor
      window.layer.addSublayer(wave)
      window.layer.addSublayer(loose)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let wireframes = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)

      let stroked = try XCTUnwrap(wireframes.first { $0.frame.y == 100 })
      XCTAssertEqual(stroked.path?.d, "M0 20Q50 -20 100 20.5")
      XCTAssertEqual(stroked.path?.stroke, ReplayColor(red: 0, green: 0, blue: 255))
      XCTAssertEqual(stroked.path?.lineWidth, 3)
      XCTAssertEqual(stroked.path?.dash, [4, 2])
      XCTAssertNil(stroked.background)
      let filled = try XCTUnwrap(wireframes.first { $0.path?.fill != nil && $0.frame.y != 100 })
      XCTAssertEqual(filled.frame, ReplayRect(x: 10, y: 310, width: 30, height: 20))
      XCTAssertEqual(filled.path?.d, "M0 0L30 0L30 20L0 20Z")
      XCTAssertEqual(filled.background, ReplayColor(red: 255, green: 0, blue: 0))
    }

    @MainActor
    func testALabelThatShrinksToFitSendsItsFloorAndTruncation() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let shrinking = UILabel(frame: CGRect(x: 20, y: 100, width: 100, height: 30))
      shrinking.text = "This sentence shrinks to fit"
      shrinking.adjustsFontSizeToFitWidth = true
      shrinking.minimumScaleFactor = 0.4
      shrinking.lineBreakMode = .byTruncatingMiddle
      let plain = UILabel(frame: CGRect(x: 20, y: 200, width: 100, height: 30))
      plain.text = "Plain"
      window.addSubview(shrinking)
      window.addSubview(plain)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let texts = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.compactMap(\.wireframe.text)

      let shrunk = try XCTUnwrap(texts.first { $0.value == shrinking.text })
      XCTAssertEqual(shrunk.minimumScaleFactor ?? 0, 0.4, accuracy: 0.001)
      XCTAssertEqual(shrunk.truncation, .middle)
      let other = try XCTUnwrap(texts.first { $0.value == "Plain" })
      XCTAssertNil(other.minimumScaleFactor)
      XCTAssertNil(other.truncation)
    }

    @MainActor
    func testARunShorterThanALineOfItsFontWasShrunk() {
      XCTAssertNil(UIKitCaptureSource.shrink(of: CGRect(x: 0, y: 0, width: 100, height: 20), lineHeight: 20.3))
      XCTAssertEqual(UIKitCaptureSource.shrink(of: CGRect(x: 0, y: 0, width: 100, height: 9), lineHeight: 20), 0.45)
    }

    @MainActor
    func testALabelsBackgroundColourRidesOnItsTextUnlessTheLabelIsRounded() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let teal = UIColor(red: 0, green: 0.5, blue: 0.5, alpha: 1)
      let chip = UILabel(frame: CGRect(x: 20, y: 100, width: 100, height: 30))
      chip.text = "Front"
      chip.backgroundColor = teal
      let pill = UILabel(frame: CGRect(x: 20, y: 200, width: 100, height: 30))
      pill.text = "Back"
      pill.backgroundColor = teal
      pill.layer.cornerRadius = 15
      pill.layer.masksToBounds = true
      window.addSubview(chip)
      window.addSubview(pill)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let wireframes = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)

      let fill = ReplayColor(red: 0, green: 128, blue: 128)
      let chipText = try XCTUnwrap(wireframes.first { $0.kind == .text && $0.frame.y == 100 })
      XCTAssertEqual(chipText.background, fill)
      XCTAssertFalse(wireframes.contains { $0.kind == .shape && $0.frame.y == 100 })
      let pillShape = try XCTUnwrap(wireframes.first { $0.kind == .shape && $0.frame.y == 200 })
      XCTAssertEqual(pillShape.background, fill)
      XCTAssertEqual(pillShape.cornerRadius, 15)
      XCTAssertNil(wireframes.first { $0.kind == .text && $0.frame.y == 200 }?.background)
    }

    @MainActor
    func testAGradientLayerBecomesAShapeWithItsGradient() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let opaque = CAGradientLayer()
      opaque.frame = CGRect(x: 20, y: 100, width: 200, height: 80)
      opaque.colors = [UIColor.red.cgColor, UIColor.blue.cgColor]
      opaque.locations = [0.2, 0.8]
      opaque.startPoint = CGPoint(x: 0, y: 0.5)
      opaque.endPoint = CGPoint(x: 1, y: 0.5)
      opaque.cornerRadius = 12
      let scrim = CAGradientLayer()
      scrim.frame = CGRect(x: 20, y: 300, width: 200, height: 80)
      scrim.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
      window.layer.addSublayer(opaque)
      window.layer.addSublayer(scrim)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let wireframes = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)

      let card = try XCTUnwrap(wireframes.first { $0.frame.y == 100 })
      XCTAssertEqual(card.kind, .shape)
      XCTAssertEqual(card.cornerRadius, 12)
      XCTAssertEqual(card.gradient?.kind, .axial)
      XCTAssertEqual(card.gradient?.colors, [ReplayColor(red: 255, green: 0, blue: 0), ReplayColor(red: 0, green: 0, blue: 255)])
      XCTAssertEqual(card.gradient?.locations.map { ($0 * 1000).rounded() / 1000 }, [0.2, 0.8])
      XCTAssertEqual(card.gradient?.startX, 0)
      XCTAssertEqual(card.gradient?.endX, 1)
      XCTAssertEqual(card.background, ReplayColor(red: 128, green: 0, blue: 128))
      let overlay = try XCTUnwrap(wireframes.first { $0.frame.y == 300 })
      XCTAssertEqual(overlay.gradient?.colors.count, 2)
      XCTAssertNil(overlay.background)
    }

    @MainActor
    func testAShapeLayersPathIsBuiltAgainOnlyWhenItChanges() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let line = CAShapeLayer()
      line.frame = CGRect(x: 20, y: 100, width: 100, height: 40)
      line.path = CGPath(rect: CGRect(x: 0, y: 0, width: 10, height: 10), transform: nil)
      line.fillColor = nil
      line.strokeColor = UIColor.red.cgColor
      line.lineWidth = 2
      window.layer.addSublayer(line)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })
      func shape() -> Wireframe? {
        source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe).first { $0.path != nil }
      }

      let first = shape()
      let unchanged = shape()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      line.position.y += 100
      CATransaction.commit()
      let moved = shape()
      line.strokeColor = UIColor.blue.cgColor
      let recoloured = shape()
      line.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 10, height: 10), transform: nil)
      let reshaped = shape()

      XCTAssertEqual(unchanged?.path, first?.path)
      XCTAssertEqual(moved?.frame.y, 200)
      XCTAssertEqual(moved?.path, first?.path)
      XCTAssertEqual(recoloured?.path?.stroke, ReplayColor(red: 0, green: 0, blue: 255))
      XCTAssertNotEqual(reshaped?.path?.d, first?.path?.d)
    }

    @MainActor
    func testAGradientIsReadAgainOnlyWhenItChanges() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let layer = CAGradientLayer()
      layer.frame = CGRect(x: 20, y: 100, width: 200, height: 80)
      layer.colors = [UIColor.red.cgColor, UIColor.blue.cgColor]
      window.layer.addSublayer(layer)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })
      func gradient() -> ReplayGradient? {
        source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe).first { $0.frame.y == 100 }?.gradient
      }

      let first = gradient()
      let unchanged = gradient()
      layer.colors = [UIColor.green.cgColor, UIColor.blue.cgColor]
      let recoloured = gradient()
      layer.endPoint = CGPoint(x: 1, y: 1)
      let turned = gradient()

      XCTAssertEqual(unchanged, first)
      XCTAssertEqual(recoloured?.colors.first, ReplayColor(red: 0, green: 255, blue: 0))
      XCTAssertEqual(turned?.endY, 1)
    }

    @MainActor
    func testTextCarriesItsFontWeight() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      for (index, weight) in [UIFont.Weight.regular, .semibold, .bold].enumerated() {
        let label = UILabel(frame: CGRect(x: 20, y: 100 + 40 * CGFloat(index), width: 300, height: 30))
        label.text = "Weight \(index)"
        label.font = .systemFont(ofSize: 17, weight: weight)
        window.addSubview(label)
      }
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none)), touches: { _ in }, clicks: { _ in })

      let texts = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.compactMap(\.wireframe.text)

      XCTAssertEqual(texts.map(\.value), ["Weight 0", "Weight 1", "Weight 2"])
      XCTAssertEqual(texts.map(\.weight), [nil, 600, 700])
    }
  }
#endif

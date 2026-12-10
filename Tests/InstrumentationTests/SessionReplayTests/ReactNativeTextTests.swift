/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  @testable import SessionReplay
  import UIKit
  import XCTest

  /// Stands in for React Native's Fabric paragraph view, which publishes `attributedText`.
  @objc(RCTParagraphComponentView)
  private final class FabricParagraphView: UIView {
    @objc var attributedText: NSAttributedString?
  }

  /// Stands in for `RCTParagraphTextView`, the subview a Fabric paragraph draws its text in.
  private final class ParagraphTextView: UIView {
    override func draw(_ rect: CGRect) {
      UIColor.black.setFill()
      UIRectFill(bounds.insetBy(dx: 2, dy: 4))
    }
  }

  /// Registers a stand-in for React Native's legacy `RCTTextView`, whose text lives in Objective-C
  /// instance variables as it does in React Native.
  private let legacyTextViewClass: AnyClass = {
    if let existing = NSClassFromString("RCTTextView") { return existing }
    let made: AnyClass = objc_allocateClassPair(UIView.self, "RCTTextView", 0)!
    class_addIvar(made, "_textStorage", MemoryLayout<AnyObject>.size, UInt8(MemoryLayout<AnyObject>.alignment.trailingZeroBitCount), "@")
    class_addIvar(made, "_contentFrame", MemoryLayout<CGRect>.size, UInt8(MemoryLayout<CGRect>.alignment.trailingZeroBitCount),
                  "{CGRect={CGPoint=dd}{CGSize=dd}}")
    objc_registerClassPair(made)
    return made
  }()

  @MainActor
  private func legacyTextView(_ text: NSAttributedString, frame: CGRect, contentFrame: CGRect) -> UIView {
    let view = (legacyTextViewClass as! UIView.Type).init(frame: frame)
    object_setIvarWithStrongDefault(view, class_getInstanceVariable(legacyTextViewClass, "_textStorage")!, NSTextStorage(attributedString: text))
    let offset = ivar_getOffset(class_getInstanceVariable(legacyTextViewClass, "_contentFrame")!)
    Unmanaged.passUnretained(view).toOpaque().advanced(by: offset).storeBytes(of: contentFrame, as: CGRect.self)
    return view
  }

  final class ReactNativeTextTests: XCTestCase {
    @MainActor
    private func replayed(_ window: UIWindow, _ privacy: ReplayPrivacy) -> [Wireframe] {
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })
      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      return ReplayFrameBuilder.frame(timestamp: Date(), viewport: capture.viewport, screen: nil, captured: capture.wireframes,
                                      privacy: privacy, maximumWireframes: 1500).wireframes
    }

    @MainActor
    private func window() -> UIWindow {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      return window
    }

    @MainActor
    func testFabricParagraphsBecomeStyledText() throws {
      let window = window()
      let paragraph = FabricParagraphView(frame: CGRect(x: 16, y: 120, width: 300, height: 24))
      paragraph.attributedText = NSAttributedString(string: "Welcome back", attributes: [
        .font: UIFont.boldSystemFont(ofSize: 20),
        .foregroundColor: UIColor(red: 1, green: 0, blue: 0, alpha: 1),
      ])
      window.addSubview(paragraph)

      let text = try XCTUnwrap(replayed(window, ReplayPrivacy(text: .none)).first { $0.text?.value == "Welcome back" })

      XCTAssertEqual(text.frame.x, 16)
      XCTAssertEqual(text.frame.y, 120, accuracy: 1)
      XCTAssertLessThan(text.frame.width, 300)
      XCTAssertEqual(text.text?.fontSize, 20)
      XCTAssertEqual(text.text?.isBold, true)
      XCTAssertEqual(text.text?.color, ReplayColor(red: 255, green: 0, blue: 0))
      XCTAssertEqual(text.text?.maximumLines, 1)
    }

    @MainActor
    func testAFabricParagraphsDrawingSubviewIsNotAPlaceholderOverItsText() throws {
      let window = window()
      let paragraph = FabricParagraphView(frame: CGRect(x: 16, y: 120, width: 300, height: 24))
      paragraph.attributedText = NSAttributedString(string: "Year in Pixels", attributes: [.font: UIFont.boldSystemFont(ofSize: 20)])
      let drawing = ParagraphTextView(frame: paragraph.bounds)
      paragraph.addSubview(drawing)
      window.addSubview(paragraph)
      drawing.layer.displayIfNeeded()
      XCTAssertNotNil(drawing.layer.contents)
      let unread = FabricParagraphView(frame: CGRect(x: 16, y: 200, width: 300, height: 24))
      let unreadDrawing = ParagraphTextView(frame: unread.bounds)
      unread.addSubview(unreadDrawing)
      window.addSubview(unread)
      unreadDrawing.layer.displayIfNeeded()

      let result = replayed(window, ReplayPrivacy(text: .none))

      XCTAssertNotNil(result.first { $0.text?.value == "Year in Pixels" })
      XCTAssertEqual(result.filter { $0.label == "drawn" }.map(\.frame.y), [200])
    }

    @MainActor
    func testReactNativeTextIsMaskedByDefault() {
      let window = window()
      let paragraph = FabricParagraphView(frame: CGRect(x: 16, y: 120, width: 300, height: 24))
      paragraph.attributedText = NSAttributedString(string: "Balance $1,024")
      window.addSubview(paragraph)

      let result = replayed(window, .default)

      XCTAssertFalse(result.contains { $0.text?.value != nil }, "\(result.compactMap(\.text?.value))")
      XCTAssertTrue(result.contains { $0.text?.maskedLength == "Balance $1,024".count })
    }

    @MainActor
    func testLegacyTextViewsDrawTheirStorageAtTheContentFrame() throws {
      let window = window()
      let view = legacyTextView(NSAttributedString(string: "Legacy text", attributes: [.font: UIFont.systemFont(ofSize: 14)]),
                                frame: CGRect(x: 10, y: 200, width: 200, height: 60),
                                contentFrame: CGRect(x: 8, y: 4, width: 184, height: 52))
      window.addSubview(view)

      let text = try XCTUnwrap(replayed(window, ReplayPrivacy(text: .none)).first { $0.text?.value == "Legacy text" })

      XCTAssertEqual(text.frame.x, 18)
      XCTAssertEqual(text.frame.y, 204)
      XCTAssertEqual(text.text?.fontSize, 14)
    }

    @MainActor
    func testParagraphsBecomeOneTextPerLineWhereTextKitBreaksThem() throws {
      let window = window()
      let paragraph = FabricParagraphView(frame: CGRect(x: 20, y: 100, width: 120, height: 200))
      let style = NSMutableParagraphStyle()
      style.minimumLineHeight = 30
      style.maximumLineHeight = 30
      paragraph.attributedText = NSAttributedString(string: "one two three four five six seven eight", attributes: [
        .font: UIFont.systemFont(ofSize: 16), .paragraphStyle: style,
      ])
      window.addSubview(paragraph)

      let lines = replayed(window, ReplayPrivacy(text: .none)).filter { $0.text != nil }
      let again = replayed(window, ReplayPrivacy(text: .none)).filter { $0.text != nil }

      XCTAssertGreaterThan(lines.count, 2)
      XCTAssertEqual(lines.compactMap(\.text?.value).joined(separator: " "), "one two three four five six seven eight")
      XCTAssertEqual(lines.map(\.frame.y), (0 ..< lines.count).map { 100 + Double($0) * 30 })
      XCTAssertTrue(lines.allSatisfy { $0.text?.maximumLines == 1 && $0.frame.width <= 120 })
      XCTAssertTrue(lines.allSatisfy { $0.text?.fitsFrameWidth == true })
      XCTAssertEqual(Set(lines.map(\.id)).count, lines.count)
      XCTAssertEqual(again.map(\.id), lines.map(\.id))
    }

    @MainActor
    func testTemplateImagesAreSentInTheirTint() throws {
      let window = window()
      let black = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
        UIColor.black.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
      }
      let icon = UIImageView(image: black.withRenderingMode(.alwaysTemplate))
      icon.frame = CGRect(x: 10, y: 10, width: 24, height: 24)
      icon.tintColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
      window.addSubview(icon)
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none, images: .content)),
                                      touches: { _ in }, clicks: { _ in })

      var capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      let resource = try XCTUnwrap(capture.finish?(&capture.wireframes).first)
      let image = try XCTUnwrap(UIImage(data: resource.data)?.cgImage)
      var pixel = [UInt8](repeating: 0, count: 4)
      let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))

      XCTAssertGreaterThan(pixel[0], 200)
      XCTAssertLessThan(pixel[1], 50)
    }

    @MainActor
    func testIconFontGlyphsAreSentAsAnImageOfTheGlyph() throws {
      let window = window()
      let chevron = FabricParagraphView(frame: CGRect(x: 300, y: 100, width: 20, height: 24))
      chevron.attributedText = NSAttributedString(string: "\u{F105}", attributes: [
        .font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor(red: 0, green: 0, blue: 1, alpha: 1),
      ])
      let label = FabricParagraphView(frame: CGRect(x: 16, y: 100, width: 200, height: 24))
      label.attributedText = NSAttributedString(string: "Language \u{F105}", attributes: [.font: UIFont.systemFont(ofSize: 17)])
      window.addSubview(chevron)
      window.addSubview(label)
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none, images: .content)),
                                      touches: { _ in }, clicks: { _ in })

      var capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      let resources = try XCTUnwrap(capture.finish?(&capture.wireframes))
      let icon = try XCTUnwrap(capture.wireframes.map(\.wireframe).first { $0.kind == .image })

      XCTAssertEqual(icon.label, "icon")
      XCTAssertNil(icon.text)
      XCTAssertEqual(icon.frame.x, 300, accuracy: 1)
      XCTAssertEqual(resources.count, 1)
      XCTAssertNotNil(UIImage(data: try XCTUnwrap(resources.first).data))
      XCTAssertEqual(capture.wireframes.compactMap(\.wireframe.text?.value), ["Language \u{F105}"])
    }

    @MainActor
    func testALineMixingAnIconGlyphWithTextIsSentAsTextAndNeverRasterised() throws {
      let window = window()
      let lines = ["Language \u{F105}", "\u{F105} Back", "\u{F105}a", "1\u{E000}"]
      for (index, line) in lines.enumerated() {
        let label = FabricParagraphView(frame: CGRect(x: 16, y: 100 + CGFloat(index) * 40, width: 300, height: 24))
        label.attributedText = NSAttributedString(string: line, attributes: [.font: UIFont.systemFont(ofSize: 17)])
        window.addSubview(label)
      }
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none, images: .content)),
                                      touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)

      XCTAssertNil(capture.finish)
      XCTAssertFalse(capture.wireframes.contains { $0.wireframe.kind == .image })
      XCTAssertEqual(Set(capture.wireframes.compactMap(\.wireframe.text?.value)), Set(lines))
    }

    @MainActor
    func testIconGlyphsAreNeverRenderedUnlessImagesAreCaptured() {
      let window = window()
      let chevron = FabricParagraphView(frame: CGRect(x: 300, y: 100, width: 20, height: 24))
      chevron.attributedText = NSAttributedString(string: "\u{F105}", attributes: [.font: UIFont.systemFont(ofSize: 20)])
      window.addSubview(chevron)
      for text in [ReplayPrivacy.TextMasking.all, .inputs, .none] {
        for maps in [ReplayPrivacy.MapCapture.placeholder, .camera] {
          let privacy = ReplayPrivacy(text: text, images: .placeholder, maps: maps)
          let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: privacy), touches: { _ in }, clicks: { _ in })

          let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)

          XCTAssertNil(capture.finish, "\(privacy)")
          XCTAssertEqual(capture.wireframes.filter { $0.wireframe.kind == .image }.map(\.wireframe.label), ["icon"], "\(privacy)")
        }
      }
    }

    @MainActor
    func testABackgroundSublayerBehindItsSiblingsIsPaintedFirst() throws {
      let window = window()
      let card = UIView(frame: CGRect(x: 0, y: 100, width: 390, height: 100))
      let paragraph = FabricParagraphView(frame: CGRect(x: 16, y: 20, width: 300, height: 24))
      paragraph.attributedText = NSAttributedString(string: "Card title")
      card.addSubview(paragraph)
      let background = CALayer()
      background.frame = card.bounds
      background.backgroundColor = UIColor.systemBlue.cgColor
      background.zPosition = -1024
      card.layer.addSublayer(background)
      window.addSubview(card)

      let result = replayed(window, ReplayPrivacy(text: .none))
      let backgroundIndex = try XCTUnwrap(result.firstIndex { $0.kind == .shape && $0.frame.height == 100 })
      let textIndex = try XCTUnwrap(result.firstIndex { $0.text?.value == "Card title" })

      XCTAssertLessThan(backgroundIndex, textIndex)
    }
  }
#endif

/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import SwiftUI
  import UIKit
  import XCTest

  final class SwiftUIDisplayListTests: XCTestCase {
    @MainActor
    func testReadsTextAndFramesFromHostingViewDisplayList() throws {
      let host = UIHostingController(rootView: VStack(spacing: 20) {
        Text("Replay title").font(.title)
        Text("Second line of body text")
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }

      let runs = read(host, budgetPerCall: 1)

      XCTAssertEqual(runs.texts.compactMap(\.text?.string), ["Replay title", "Second line of body text"])
      let title = try XCTUnwrap(runs.texts.first)
      XCTAssertGreaterThan(title.frame.width, 50)
      XCTAssertLessThan(title.frame.width, 390)
      XCTAssertGreaterThan(runs.texts[1].frame.minY, title.frame.maxY)
    }

    @MainActor
    func testReadThatExceedsItsBudgetResumesOnLaterCalls() {
      let host = UIHostingController(rootView: VStack(spacing: 8) {
        ForEach(0 ..< 12, id: \.self) { Text("Row \($0)") }
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }

      let runs = read(host, budgetPerCall: 0.000_001, until: 12)

      XCTAssertEqual(runs.texts.compactMap(\.text?.string), (0 ..< 12).map { "Row \($0)" })
      XCTAssertGreaterThan(runs.calls, 2)
    }

    @MainActor
    func testTextInAScrollViewFollowsItsScrollPosition() throws {
      let host = UIHostingController(rootView: ScrollView {
        VStack(spacing: 20) {
          Text("Scrolled title").font(.title)
          ForEach(0 ..< 40, id: \.self) { Text("Row \($0)") }
        }
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      host.additionalSafeAreaInsets = UIEdgeInsets(top: 62, left: 0, bottom: 0, right: 0)
      let title = try XCTUnwrap(read(host, budgetPerCall: 1, until: 41).texts.first { $0.text?.string == "Scrolled title" })
      let scrollView = try XCTUnwrap(scrollViews(in: host.view).first)
      let before = title.frame(in: host.view)
      XCTAssertGreaterThan(scrollView.adjustedContentInset.top, 0)
      XCTAssertEqual(before.minY, title.frame.minY + scrollView.adjustedContentInset.top, accuracy: 0.5,
                     "text sits below the scroll view's top inset, which the display list does not carry")

      scrollView.contentOffset.y += 100

      XCTAssertEqual(title.frame(in: host.view).minY, before.minY - 100, accuracy: 0.5)
      XCTAssertEqual(title.frame(in: host.view).minX, before.minX, accuracy: 0.5)
    }

    @MainActor
    func testReturnsNilForPlainUIKitView() {
      var budget: TimeInterval = 1
      XCTAssertNil(SwiftUIDisplayList.runs(in: UIView(), budget: &budget))
    }

    @MainActor
    func testReadsImagesWithTheColourATemplateIsFilledWith() throws {
      let bitmap = Self.bitmap()
      let host = UIHostingController(rootView: VStack(spacing: 12) {
        Image(uiImage: bitmap).resizable().frame(width: 120, height: 80)
        Image(uiImage: bitmap).renderingMode(.template).resizable().frame(width: 100, height: 24).foregroundStyle(Color(red: 0, green: 0, blue: 1))
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }

      let images = read(host, budgetPerCall: 1).texts.compactMap { run -> (CGRect, CGImage, UIColor?)? in
        if case let .image(image, tint) = run.content { return (run.frame, image, tint) }
        return nil
      }

      XCTAssertEqual(images.count, 2)
      XCTAssertEqual(images.map(\.0.size), [CGSize(width: 120, height: 80), CGSize(width: 100, height: 24)])
      XCTAssertNil(images.first?.2)
      var blue: CGFloat = 0
      var red: CGFloat = 0
      try XCTUnwrap(images.last?.2).getRed(&red, green: nil, blue: &blue, alpha: nil)
      XCTAssertEqual(red, 0, accuracy: 0.05)
      XCTAssertEqual(blue, 1, accuracy: 0.05)
    }

    @MainActor
    func testReadsADividerAsAFill() throws {
      let host = UIHostingController(rootView: VStack(spacing: 12) {
        Text("Above")
        Divider()
        Text("Below")
      }.padding(32))
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }

      let fills = read(host, budgetPerCall: 1, until: 3).texts.compactMap { run -> CGRect? in
        if case .fill = run.content { return run.frame }
        return nil
      }

      let divider = try XCTUnwrap(fills.first { $0.height <= 1 })
      XCTAssertEqual(divider.width, 390 - 64, accuracy: 1)
    }

    @MainActor
    func testCapturesADividerAsAHairlineShapeWithItsOverlayOnTop() throws {
      let host = UIHostingController(rootView: VStack(spacing: 12) {
        Text("Above")
        Divider().overlay(Color(red: 1, green: 0, blue: 0))
        Text("Below")
      }.padding(32))
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      _ = read(host, budgetPerCall: 1, until: 4)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let wireframes: [Wireframe] = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)
      let shapes = wireframes.filter { (wireframe: Wireframe) -> Bool in
        wireframe.kind == .shape && wireframe.frame.height <= 1 && wireframe.frame.width > 300
      }

      XCTAssertEqual(shapes.last?.background, ReplayColor(red: 255, green: 0, blue: 0))
      XCTAssertEqual(shapes.last?.frame.height ?? 0, 1, accuracy: 0.001)
    }

    @MainActor
    func testAnOpacityEffectFadesTheRunsInside() throws {
      let host = UIHostingController(rootView: VStack {
        Text("Opaque")
        Text("Faded").opacity(0.3)
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }

      let runs = read(host, budgetPerCall: 1).texts

      XCTAssertEqual(try XCTUnwrap(runs.first { $0.text?.string == "Opaque" }).opacity, 1)
      XCTAssertEqual(try XCTUnwrap(runs.first { $0.text?.string == "Faded" }).opacity, 0.3, accuracy: 0.001)
    }

    @MainActor
    func testARunKeepsItsKeyWhenARunBeforeItAppears() throws {
      let model = InsertModel()
      let host = UIHostingController(rootView: Inserting(model: model))
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      let before = try XCTUnwrap(read(host, budgetPerCall: 1, until: 1).texts.first { $0.text?.string == "Stable" })

      model.inserted = true
      let after = read(host, budgetPerCall: 1, until: 2).texts

      XCTAssertEqual(after.compactMap(\.text?.string), ["Inserted", "Stable"])
      XCTAssertEqual(try XCTUnwrap(after.first { $0.text?.string == "Stable" }).key, before.key)
      XCTAssertNotEqual(after[0].key, before.key)
    }

    @MainActor
    func testCapturesASwiftUIImageAsAnImageWireframeWithItsResource() throws {
      let host = UIHostingController(rootView: Image(uiImage: Self.bitmap()).resizable().frame(width: 120, height: 80))
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      _ = read(host, budgetPerCall: 1, until: 1)
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none, images: .content)),
                                      touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      var wireframes = capture.wireframes
      let resources = capture.finish?(&wireframes) ?? []

      let image = try XCTUnwrap(wireframes.map(\.wireframe).first { $0.kind == .image && $0.frame.width == 120 })
      XCTAssertEqual(image.frame.height, 80)
      XCTAssertEqual(resources.map(\.id), [try XCTUnwrap(image.imageId)])
    }

    @MainActor
    func testARunTakesTheOpacityOfTheLayerThatDrawsIt() throws {
      let host = UIHostingController(rootView: Image(uiImage: Self.bitmap()).resizable().frame(width: 120, height: 80))
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      _ = read(host, budgetPerCall: 1, until: 1)
      let imageLayer = try XCTUnwrap(Self.layers(in: host.view.layer).first { NSStringFromClass(type(of: $0)) == "SwiftUI.ImageLayer" })
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      imageLayer.opacity = 0.4
      CATransaction.commit()
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)

      let image = try XCTUnwrap(capture.wireframes.map(\.wireframe).first { $0.kind == .image && $0.frame.width == 120 })
      XCTAssertEqual(image.opacity, 0.4, accuracy: 0.01)
    }

    @MainActor
    func testAnImageWhoseLayerIsGoneIsNotCaptured() throws {
      let host = UIHostingController(rootView: VStack {
        Image(uiImage: Self.bitmap()).resizable().frame(width: 120, height: 80)
        Image(uiImage: Self.bitmap()).resizable().frame(width: 200, height: 60)
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      _ = read(host, budgetPerCall: 1, until: 2)
      let imageLayers = Self.layers(in: host.view.layer).filter { NSStringFromClass(type(of: $0)) == "SwiftUI.ImageLayer" }
      let gone = try XCTUnwrap(imageLayers.first { $0.bounds.width == 120 })
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      gone.isHidden = true
      CATransaction.commit()
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)

      let widths = capture.wireframes.map(\.wireframe).filter { $0.kind == .image }.map(\.frame.width)
      XCTAssertEqual(widths, [200])
    }

    @MainActor
    func testTextWhoseLayerIsGoneIsNotCaptured() throws {
      let host = UIHostingController(rootView: VStack(spacing: 40) {
        Text("Shown").font(.title)
        Text("Gone").font(.title)
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      let runs = read(host, budgetPerCall: 1, until: 2).texts
      let goneFrame = try XCTUnwrap(runs.first { $0.text?.string == "Gone" }).frame(in: host.view)
      let drawingLayers = Self.layers(in: host.view.layer).filter { NSStringFromClass(type(of: $0)).hasSuffix("CGDrawingLayer") }
      let gone = try XCTUnwrap(drawingLayers.first { host.view.layer.convert($0.bounds, from: $0).intersects(goneFrame) })
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      gone.isHidden = true
      CATransaction.commit()
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none)), touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)

      let texts = capture.wireframes.compactMap { $0.wireframe.text?.value }
      XCTAssertEqual(texts, ["Shown"])
    }

    @MainActor
    func testTextRecordsTheColourOfALinkInIt() throws {
      var value = AttributedString("Learn more about our privacy policy")
      let link = try XCTUnwrap(value.range(of: "privacy policy"))
      value[link].foregroundColor = Color(red: 0, green: 0, blue: 1)
      let host = UIHostingController(rootView: Text(value).foregroundStyle(Color.black))
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      _ = read(host, budgetPerCall: 1, until: 1)
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none)), touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)

      let text = try XCTUnwrap(capture.wireframes.compactMap(\.wireframe.text).first { $0.value?.hasPrefix("Learn") == true })
      XCTAssertEqual(text.color?.hex, "000000")
      XCTAssertEqual(text.colorRuns, [ReplayText.ColorRun(start: 21, length: 14, color: ReplayColor(red: 0, green: 0, blue: 255))])
    }

    @MainActor
    func testATemplateImageInAScrollViewIsCapturedBesideAnImageOutsideIt() throws {
      let host = UIHostingController(rootView: VStack {
        ScrollView {
          Image(uiImage: Self.bitmap()).renderingMode(.template).resizable().scaledToFit()
            .frame(height: 24).frame(maxWidth: .infinity).foregroundStyle(.white)
        }
        Image(uiImage: Self.bitmap()).resizable().frame(width: 200, height: 60)
      }.background(Color.black))
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      _ = read(host, budgetPerCall: 1, until: 2)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)

      let heights = capture.wireframes.map(\.wireframe).filter { $0.kind == .image }.map(\.frame.height).sorted()
      XCTAssertEqual(heights, [24, 60])
    }

    @MainActor
    func testTextRecordsTheGenericFamilyOfItsFont() throws {
      let host = UIHostingController(rootView: VStack {
        Text("Georgia").font(.custom("Georgia", size: 28))
        Text("Mono").font(.system(size: 17, design: .monospaced))
        Text("Rounded").font(.system(size: 17, design: .rounded))
        Text("Default").font(.system(size: 17))
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      _ = read(host, budgetPerCall: 1, until: 4)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)

      let families = Dictionary(uniqueKeysWithValues: capture.wireframes.compactMap { $0.wireframe.text }
        .compactMap { text in text.value.map { ($0, text.family?.rawValue ?? "default") } })
      XCTAssertEqual(families, ["Georgia": "serif", "Mono": "mono", "Rounded": "rounded", "Default": "default"])
    }

    @MainActor
    func testTintedGlassIsCapturedInItsTint() throws {
      guard #available(iOS 26.0, *) else { throw XCTSkip("Liquid Glass needs iOS 26") }
      let tint = Color(red: 51 / 255, green: 102 / 255, blue: 204 / 255)
      let host = UIHostingController(rootView: Text("Next").padding().glassEffect(.regular.tint(tint), in: Capsule()))
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      _ = read(host, budgetPerCall: 1, until: 2)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)

      let tinted = capture.wireframes.map(\.wireframe).filter { $0.kind == .shape && $0.background?.hex == "3366cc" }
      XCTAssertEqual(tinted.count, 1)
      XCTAssertGreaterThan(try XCTUnwrap(tinted.first).cornerRadius, 10)
    }

    private static func layers(in layer: CALayer) -> [CALayer] {
      [layer] + (layer.sublayers ?? []).flatMap { layers(in: $0) }
    }

    private final class InsertModel: ObservableObject {
      @Published var inserted = false
    }

    private struct Inserting: View {
      @ObservedObject var model: InsertModel
      var body: some View {
        VStack {
          if model.inserted { Text("Inserted") }
          Text("Stable")
        }
      }
    }

    private static func bitmap() -> UIImage {
      UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40)).image { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
      }
    }

    @MainActor
    private func scrollViews(in view: UIView) -> [UIScrollView] {
      view.subviews.flatMap { ($0 as? UIScrollView).map { [$0] } ?? scrollViews(in: $0) }
    }

    @MainActor
    private func read(_ host: UIViewController, budgetPerCall: TimeInterval, until count: Int = 2) -> (texts: [SwiftUIDisplayList.Run], calls: Int) {
      var runs: [SwiftUIDisplayList.Run] = []
      var calls = 0
      let deadline = Date().addingTimeInterval(5)
      while runs.count < count, Date() < deadline {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        var budget = budgetPerCall
        runs = SwiftUIDisplayList.runs(in: host.view, budget: &budget) ?? []
        calls += 1
      }
      return (runs, calls)
    }
  }
#endif

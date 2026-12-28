/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import SwiftUI
  import UIKit
  import XCTest

  /// A window with views, captured and masked the way replay sends it.
  @MainActor
  private final class Screen {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

    init() { window.isHidden = false }

    func replayed(_ privacy: ReplayPrivacy) -> [Wireframe] {
      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      return ReplayFrameBuilder.frame(timestamp: Date(), viewport: capture.viewport, screen: nil, captured: capture.wireframes,
                                      privacy: privacy, maximumWireframes: 1500).wireframes
    }

    @discardableResult
    func field(_ text: String, y: CGFloat = 100, in parent: UIView? = nil, configure: (UITextField) -> Void = { _ in }) -> UITextField {
      let field = UITextField(frame: CGRect(x: 20, y: y, width: 300, height: 44))
      field.borderStyle = .roundedRect
      field.text = text
      configure(field)
      (parent ?? window).addSubview(field)
      field.layoutIfNeeded()
      return field
    }

    func label(_ text: String, y: CGFloat, in parent: UIView) {
      let label = UILabel(frame: CGRect(x: 20, y: y, width: 300, height: 30))
      label.text = text
      parent.addSubview(label)
    }

    func show(_ host: UIViewController, until ready: ([Wireframe]) -> Bool) {
      window.rootViewController = host
      let deadline = Date().addingTimeInterval(10)
      var result: [Wireframe] = []
      while Date() < deadline {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        result = replayed(ReplayPrivacy(text: .none))
        if ready(result) { return }
      }
      XCTFail("the hosted view never rendered what the test needs: \(texts(result))")
    }
  }

  private func texts(_ wireframes: [Wireframe]) -> [String] { wireframes.compactMap(\.text?.value) }

  private func secureCount(_ wireframes: [Wireframe]) -> Int {
    wireframes.filter { $0.text?.value == nil && $0.text?.maskedLength == ReplayFrameBuilder.secureMaskedLength }.count
  }

  final class UIKitPrivacyTests: XCTestCase {
    @MainActor
    func testSensitiveContentTypesAreSecureWithoutSecureEntry() {
      let screen = Screen()
      var types: [UITextContentType] = [.password, .newPassword, .oneTimeCode, .creditCardNumber]
      if #available(iOS 17.0, *) { types += [.creditCardSecurityCode, .creditCardExpiration] }
      for (index, type) in types.enumerated() {
        screen.field("secret-\(index)", y: CGFloat(60 + index * 50)) { $0.textContentType = type }
      }

      let result = screen.replayed(ReplayPrivacy(text: .none))

      XCTAssertFalse(texts(result).contains { $0.contains("secret") }, "\(texts(result))")
      XCTAssertGreaterThanOrEqual(secureCount(result), types.count)
    }

    @MainActor
    func testSecureEntryIsSentAtAFixedLength() {
      let screen = Screen()
      screen.field("a much longer password") { $0.isSecureTextEntry = true }

      let result = screen.replayed(ReplayPrivacy(text: .none))

      XCTAssertFalse(texts(result).contains { $0.contains("password") }, "\(texts(result))")
      XCTAssertEqual(result.compactMap(\.text?.maskedLength).filter { $0 > 0 }, [ReplayFrameBuilder.secureMaskedLength])
    }

    @MainActor
    func testTextInsideAnInputTakesTheInputsRole() {
      let screen = Screen()
      screen.field("ada@example.com") { $0.placeholder = "Email" }

      let result = screen.replayed(ReplayPrivacy(text: .inputs))

      XCTAssertFalse(texts(result).contains { $0.contains("ada@example.com") }, "\(texts(result))")
    }

    @MainActor
    func testAMaskOverrideMasksItsSubtreeWhenMaskingIsOff() {
      let screen = Screen()
      let card = UIView(frame: CGRect(x: 0, y: 100, width: 390, height: 200))
      card.sessionReplayPrivacy = .mask
      screen.label("Balance $1,024", y: 20, in: card)
      screen.window.addSubview(card)
      screen.label("Welcome", y: 400, in: screen.window)

      let result = screen.replayed(ReplayPrivacy(text: .none))

      XCTAssertEqual(texts(result), ["Welcome"])
      XCTAssertTrue(result.contains { $0.text?.maskedLength == "Balance $1,024".count })
    }

    @MainActor
    func testAnUnmaskOverrideShowsItsSubtreeButNotSecureText() {
      let screen = Screen()
      let header = UIView(frame: CGRect(x: 0, y: 100, width: 390, height: 300))
      header.sessionReplayPrivacy = .unmask
      screen.window.addSubview(header)
      screen.label("Checkout", y: 20, in: header)
      screen.field("hunter2", y: 100, in: header) { $0.isSecureTextEntry = true }

      let result = screen.replayed(.default)

      XCTAssertEqual(texts(result), ["Checkout"])
      XCTAssertEqual(secureCount(result), 1)
    }

    @MainActor
    func testAnOverrideSetByKeyMasksLikeTheSwiftProperty() {
      let screen = Screen()
      let card = UIView(frame: CGRect(x: 0, y: 100, width: 390, height: 200))
      card.setValue("mask", forKey: "sessionReplayPrivacyValue")
      screen.label("Balance $1,024", y: 20, in: card)
      screen.window.addSubview(card)

      let result = screen.replayed(ReplayPrivacy(text: .none))

      XCTAssertEqual(card.sessionReplayPrivacy, .mask)
      XCTAssertEqual(texts(result), [])
      card.setValue("unknown", forKey: "sessionReplayPrivacyValue")
      XCTAssertNil(card.sessionReplayPrivacy)
    }

    @MainActor
    func testAHiddenViewBecomesAnEmptyPlaceholder() {
      let screen = Screen()
      let panel = UIView(frame: CGRect(x: 0, y: 100, width: 390, height: 200))
      panel.sessionReplayPrivacy = .hide
      screen.label("Account 1234", y: 20, in: panel)
      screen.window.addSubview(panel)

      let result = screen.replayed(ReplayPrivacy(text: .none))

      XCTAssertTrue(texts(result).isEmpty, "\(texts(result))")
      let placeholders = result.filter { $0.kind == .placeholder }
      XCTAssertEqual(placeholders.map(\.label), ["hidden"])
      XCTAssertEqual(placeholders.first?.frame, ReplayRect(x: 0, y: 100, width: 390, height: 200))
    }

    @MainActor
    func testTouchesAreDroppedWhileASensitiveInputEditsAndOnHiddenViews() {
      let screen = Screen()
      let plain = screen.field("ada")
      let code = screen.field("", y: 200) { $0.textContentType = .oneTimeCode }
      let hidden = UIView(frame: CGRect(x: 0, y: 400, width: 390, height: 100))
      hidden.sessionReplayPrivacy = .hide
      let inside = UIButton(frame: CGRect(x: 10, y: 10, width: 80, height: 40))
      hidden.addSubview(inside)
      screen.window.addSubview(hidden)
      let source = screen.source

      XCTAssertFalse(source.suppressesTouch(on: plain))
      XCTAssertTrue(source.suppressesTouch(on: inside))
      source.editingBegan(plain)
      XCTAssertFalse(source.suppressesTouch(on: plain))
      source.editingBegan(code)
      XCTAssertTrue(source.suppressesTouch(on: plain))
      source.editingEnded(code)
      XCTAssertFalse(source.suppressesTouch(on: plain))
    }

    @MainActor
    func testSwiftUIFieldsAreInputsAndSecureFieldsAreSecure() {
      let screen = Screen()
      screen.show(UIHostingController(rootView: LoginForm())) { secureCount($0) > 0 && texts($0).contains("Sign in") }

      let shown = screen.replayed(ReplayPrivacy(text: .none))
      XCTAssertTrue(texts(shown).contains("ada@example.com"), "\(texts(shown))")
      XCTAssertFalse(texts(shown).contains { $0.contains("hunter2") }, "\(texts(shown))")

      let inputsMasked = screen.replayed(ReplayPrivacy(text: .inputs))
      XCTAssertFalse(texts(inputsMasked).contains { $0.contains("ada@example.com") }, "\(texts(inputsMasked))")
      XCTAssertTrue(texts(inputsMasked).contains("Sign in"), "\(texts(inputsMasked))")
    }

    @MainActor
    func testTheSwiftUIModifierHidesItsContent() throws {
      guard #available(iOS 16.0, *) else { throw XCTSkip("sessionReplayPrivacy(_:) needs iOS 16") }
      let screen = Screen()
      let content = VStack(spacing: 20) {
        Text("Public heading")
        Text("Account 1234").sessionReplayPrivacy(.hide)
      }
      screen.show(UIHostingController(rootView: content)) { result in
        texts(result).contains("Public heading") && result.contains { $0.label == "hidden" }
      }

      let result = screen.replayed(ReplayPrivacy(text: .none))
      XCTAssertFalse(texts(result).contains { $0.contains("1234") }, "\(texts(result))")
    }
  }

  private struct LoginForm: View {
    @State private var email = "ada@example.com"
    @State private var password = "hunter2"

    var body: some View {
      VStack(spacing: 16) {
        Text("Sign in")
        TextField("Email", text: $email)
        SecureField("Password", text: $password)
      }
      .padding()
    }
  }
#endif

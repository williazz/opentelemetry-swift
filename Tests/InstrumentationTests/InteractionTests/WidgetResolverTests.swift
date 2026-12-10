/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import InteractionInstrumentation
  import SwiftUI
  import UIKit
  import XCTest

  final class CheckoutViewController: UIViewController {}

  struct CheckoutView: View {
    var body: some View {
      Text("Checkout")
    }
  }

  @MainActor
  final class WidgetResolverTests: XCTestCase {
    private func screen() -> (UIWindow, UIViewController) {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
      let controller = CheckoutViewController()
      window.rootViewController = controller
      window.isHidden = false
      return (window, controller)
    }

    func testLabelInsideIdentifiedButtonResolvesToTheButton() {
      let (window, controller) = screen()
      let button = UIButton(type: .system)
      button.accessibilityIdentifier = "pay"
      button.setTitle("Pay", for: .normal)
      controller.view.addSubview(button)
      button.layoutIfNeeded()
      let label = button.titleLabel ?? UILabel()

      let resolved = WidgetResolver.resolve(view: label, window: window, windowPoint: .zero)

      XCTAssertEqual(resolved.widget?.id, "pay")
      XCTAssertEqual(resolved.widget?.name, "Pay")
      XCTAssertEqual(resolved.screenId, "InteractionInstrumentationTests.CheckoutViewController")
    }

    func testUnidentifiedButtonGetsAPathFromItsScreen() {
      let (window, controller) = screen()
      let stack = UIStackView()
      controller.view.addSubview(UIButton())
      controller.view.addSubview(stack)
      let first = UIButton()
      let second = UIButton()
      stack.addArrangedSubview(first)
      stack.addArrangedSubview(second)

      let id = WidgetResolver.resolve(view: second, window: window, windowPoint: .zero).widget?.id

      XCTAssertEqual(id, "InteractionInstrumentationTests.CheckoutViewController/UIView[0]/UIStackView[0]/UIButton[1]")
    }

    func testViewWithTapGestureIsAWidget() {
      let (_, controller) = screen()
      let card = UIView()
      card.addGestureRecognizer(UITapGestureRecognizer())
      let image = UIImageView()
      card.addSubview(image)
      controller.view.addSubview(card)

      XCTAssertTrue(WidgetResolver.interactiveAncestor(of: image) === card)
    }

    func testPlainViewIsNoWidget() {
      let (window, controller) = screen()
      let label = UILabel()
      controller.view.addSubview(label)

      let resolved = WidgetResolver.resolve(view: label, window: window, windowPoint: .zero)

      XCTAssertNil(resolved.widget)
      XCTAssertEqual(resolved.screenId, "InteractionInstrumentationTests.CheckoutViewController")
    }

    func testSmallestMarkedSwiftUIViewUnderTheFingerIsTheWidget() {
      let (window, controller) = screen()
      let card = WidgetMarkerView(frame: CGRect(x: 0, y: 100, width: 400, height: 200))
      card.widget = Widget(id: "order.card", name: nil)
      let pay = WidgetMarkerView(frame: CGRect(x: 20, y: 120, width: 100, height: 40))
      pay.widget = Widget(id: "order.pay", name: "Pay")
      controller.view.addSubview(card)
      controller.view.addSubview(pay)

      XCTAssertEqual(WidgetMarkerView.widget(in: window, at: CGPoint(x: 50, y: 140)), Widget(id: "order.pay", name: "Pay"))
      XCTAssertEqual(WidgetMarkerView.widget(in: window, at: CGPoint(x: 300, y: 250))?.id, "order.card")
      XCTAssertNil(WidgetMarkerView.widget(in: window, at: CGPoint(x: 300, y: 600)))
    }

    func testRemovedMarkerIsForgotten() {
      let (window, controller) = screen()
      let marker = WidgetMarkerView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
      marker.widget = Widget(id: "gone", name: nil)
      controller.view.addSubview(marker)
      marker.removeFromSuperview()

      XCTAssertNil(WidgetMarkerView.widget(in: window, at: CGPoint(x: 10, y: 10)))
    }

    func testHostingControllerScreenIsItsRootViewWithoutModifiers() {
      let plain = UIHostingController(rootView: CheckoutView())
      let modified = UIHostingController(rootView: CheckoutView().padding().background(Color.red))

      XCTAssertEqual(WidgetResolver.screenName(plain), "InteractionInstrumentationTests.CheckoutView")
      XCTAssertEqual(WidgetResolver.screenName(modified), "InteractionInstrumentationTests.CheckoutView")
    }
  }
#endif

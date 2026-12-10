/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

/// The step a screen's states drive, observed by its SwiftUI content.
@MainActor
final class SUIAStep: ObservableObject {
  @Published var value = 0
}

/// A hosting controller whose SwiftUI content follows the screen's current step.
final class SUIAHostingController: UIHostingController<AnyView> {
  let step: SUIAStep
  var observers: [NSObjectProtocol] = []

  init(step: SUIAStep, root: AnyView) {
    self.step = step
    super.init(rootView: root)
    safeAreaRegions = .container
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}

private struct SUIAStepRoot<V: View>: View {
  @ObservedObject var step: SUIAStep
  let content: (Int) -> V
  var body: some View { content(step.value) }
}

/// Hosts SwiftUI content that receives the step the tour's states set with `suiaStep`.
@MainActor
func suiaHosting<V: View>(@ViewBuilder _ content: @escaping (Int) -> V) -> UIViewController {
  let step = SUIAStep()
  return SUIAHostingController(step: step, root: AnyView(SUIAStepRoot(step: step, content: content)))
}

/// A state that sets the screen's step, optionally animated.
@MainActor
func suiaStep(_ value: Int, _ name: String, hold: Double? = nil, gesture: CoverageGesture? = nil, animated: Bool = true) -> CoverageState {
  CoverageState(name, gesture: gesture, hold: hold) { controller in
    guard let host = controller as? SUIAHostingController else { return }
    if animated { withAnimation(.easeInOut(duration: 0.4)) { host.step.value = value } } else { host.step.value = value }
  }
}

/// A state that renders the screen in dark mode; the tour resets the style on the next screen.
@MainActor
func suiaDark(hold: Double? = nil) -> CoverageState {
  CoverageState("dark", hold: hold) { $0.view.window?.overrideUserInterfaceStyle = .dark }
}

/// A state that raises Dynamic Type to an accessibility size.
@MainActor
func suiaLargeType(hold: Double? = nil) -> CoverageState {
  CoverageState("accessibility-type", hold: hold) { $0.view.window?.traitOverrides.preferredContentSizeCategory = .accessibilityLarge }
}

/// Marks the software keyboard's frame as `id` while it is on screen.
@MainActor
func suiaMarkKeyboard(_ controller: UIViewController, _ id: String) {
  guard let host = controller as? SUIAHostingController, host.observers.isEmpty else { return }
  let names: [Notification.Name] = [UIResponder.keyboardDidShowNotification, UIResponder.keyboardDidChangeFrameNotification,
                                    UIResponder.keyboardWillHideNotification]
  for name in names {
    host.observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
      let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
      let hiding = note.name == UIResponder.keyboardWillHideNotification
      MainActor.assumeIsolated {
        let visible = frame.flatMap { $0.intersection(UIScreen.main.bounds) }.flatMap { $0.height > 1 ? $0 : nil }
        Coverage.mark(rect: hiding ? nil : visible, id)
      }
    })
  }
}

/// Fixed instants, so dates render the same on every run: 2026-01-15 09:41 UTC.
let suiaDate = Date(timeIntervalSince1970: 1_768_470_060)
let suiaUTC = TimeZone(identifier: "UTC")!
let suiaLocale = Locale(identifier: "en_US")

extension View {
  /// Pins dates and formats to UTC, en_US and the Gregorian calendar.
  func suiaFixedDates() -> some View {
    environment(\.timeZone, suiaUTC)
      .environment(\.locale, suiaLocale)
      .environment(\.calendar, Calendar(identifier: .gregorian))
  }

  /// Marks this view under several ids, such as a style type and the modifier that applies it.
  func suiaCoverage(_ ids: String...) -> some View {
    ids.reduce(AnyView(self)) { view, id in AnyView(view.coverage(id)) }
  }
}

/// Places content centred on a fixed point in screen points, for states whose gesture taps it.
struct SUIAPinned<Content: View>: View {
  let x: CGFloat
  let y: CGFloat
  @ViewBuilder let content: Content

  var body: some View {
    Color.clear
      .overlay(alignment: .topLeading) { content.fixedSize().position(x: x, y: y) }
      .ignoresSafeArea()
  }
}

/// A screen with the grid's title style and free-form content.
struct SUIAPage<Content: View>: View {
  let heading: String
  let content: Content

  init(_ heading: String, @ViewBuilder content: () -> Content) {
    self.heading = heading
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(heading).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).frame(height: 20)
        .padding(.horizontal, 24)
      content
    }
    .padding(.top, 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(uiColor: .systemBackground))
  }
}

/// A colourful backdrop for materials and Liquid Glass samples.
struct SUIABackdrop: View {
  var body: some View {
    ZStack {
      LinearGradient(colors: [.orange, .pink, .purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
      HStack(spacing: 10) {
        Image(systemName: "sun.max.fill").font(.system(size: 34)).foregroundStyle(.yellow)
        Text("Backdrop").font(.system(size: 22, weight: .heavy)).foregroundStyle(.white)
      }
    }
  }
}

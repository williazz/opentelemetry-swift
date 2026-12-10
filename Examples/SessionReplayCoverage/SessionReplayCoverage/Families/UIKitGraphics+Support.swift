/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

/// Helpers shared by the UIKit graphics, navigation, presentation, media and traits families.
@MainActor
enum UIKitKit {
  static var photo: UIImage { UIImage(named: "sample-photo.jpg") ?? UIImage(systemName: "photo")! }

  static var videoURL: URL? { Bundle.main.url(forResource: "sample-video", withExtension: "mp4") }

  static func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { work() }
  }

  /// The first view under `root` whose accessibility identifier is `id`.
  static func find(_ id: String, in root: UIView?) -> UIView? {
    guard let root else { return nil }
    if root.accessibilityIdentifier == id { return root }
    for sub in root.subviews { if let hit = find(id, in: sub) { return hit } }
    return nil
  }

  static func find<T: UIView>(_ type: T.Type, in root: UIView?) -> T? {
    guard let root else { return nil }
    if let hit = root as? T { return hit }
    for sub in root.subviews { if let hit = find(type, in: sub) { return hit } }
    return nil
  }

  /// Views under `root` whose class name contains `fragment`, outermost first.
  static func views(classContaining fragment: String, in root: UIView?) -> [UIView] {
    guard let root else { return [] }
    if NSStringFromClass(type(of: root)).contains(fragment) { return [root] }
    return root.subviews.flatMap { views(classContaining: fragment, in: $0) }
  }

  static var appWindows: [UIWindow] {
    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows).filter { !($0 is TourOverlayWindow) && !$0.isHidden }
  }

  /// Polls every window for system UI drawn by a private class, such as a menu platter, and marks
  /// the first match as `id`.
  static func markSystemView(_ fragments: [String], _ id: String, tries: Int = 16) {
    for window in appWindows.reversed() {
      for fragment in fragments {
        if let hit = views(classContaining: fragment, in: window).first(where: { $0.bounds.width > 20 }) {
          Coverage.mark(hit, id)
          return
        }
      }
    }
    guard tries > 0 else { return }
    after(0.25) { markSystemView(fragments, id, tries: tries - 1) }
  }

  /// The controller to present from: the window's root, or what it already presents.
  static func presenter(for controller: UIViewController) -> UIViewController {
    var top = controller.view.window?.rootViewController ?? controller
    while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
    return top
  }

  /// Dismisses whatever the screen presents, without animation.
  static func dismissAll(_ controller: UIViewController) {
    let root = controller.view.window?.rootViewController ?? controller
    if root.presentedViewController != nil { root.dismiss(animated: false) }
  }

  /// Replaces any presentation with `presented` and marks its view, or `markView`, as `id`.
  static func present(_ presented: UIViewController, from controller: UIViewController, animated: Bool = true,
                      id: String?, markView: (@MainActor (UIViewController) -> UIView?)? = nil) {
    dismissAll(controller)
    presenter(for: controller).present(presented, animated: animated) {
      guard let id, let view = markView?(presented) ?? presented.view else { return }
      Coverage.mark(view, id)
    }
    if let id, markView == nil { Coverage.mark(presented.view, id) }
  }

  static func label(_ text: String, size: CGFloat = 15, weight: UIFont.Weight = .regular, color: UIColor = .label,
                    lines: Int = 1, align: NSTextAlignment = .natural) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    label.numberOfLines = lines
    label.textAlignment = align
    return label
  }

  /// A filler of rows, for scroll views and pages.
  static func stripes(_ count: Int, height: CGFloat = 56, title: String = "Row") -> UIStackView {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 1
    for index in 0 ..< count {
      let row = UIView()
      row.backgroundColor = index % 2 == 0 ? .secondarySystemBackground : .systemBackground
      let text = label("\(title) \(index + 1)")
      text.translatesAutoresizingMaskIntoConstraints = false
      row.addSubview(text)
      NSLayoutConstraint.activate([
        row.heightAnchor.constraint(equalToConstant: height),
        text.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 32),
        text.centerYAnchor.constraint(equalTo: row.centerYAnchor),
      ])
      stack.addArrangedSubview(row)
    }
    return stack
  }

  /// A photo filling the view, for effects that need content behind them.
  static func photoBackdrop() -> UIImageView {
    let image = UIImageView(image: photo)
    image.contentMode = .scaleAspectFill
    image.clipsToBounds = true
    return image
  }
}

/// A view whose sublayers are laid out by a closure each time the view lays out.
final class KitLayerHostView: UIView {
  private let onLayout: (KitLayerHostView) -> Void

  init(_ layers: [CALayer] = [], onLayout: @escaping (KitLayerHostView) -> Void = { host in
    host.layer.sublayers?.forEach { $0.frame = host.bounds }
  }) {
    self.onLayout = onLayout
    super.init(frame: .zero)
    layers.forEach(layer.addSublayer)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    onLayout(self)
    CATransaction.commit()
  }
}

/// A view whose subviews follow a closure each time it lays out, for samples with inner views.
final class KitLayoutView: UIView {
  private let onLayout: (KitLayoutView) -> Void

  init(_ subviews: [UIView], onLayout: @escaping (KitLayoutView) -> Void) {
    self.onLayout = onLayout
    super.init(frame: .zero)
    subviews.forEach(addSubview)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    onLayout(self)
  }
}

/// A full-screen layout for screens that aren't a grid: a title, then views placed by a closure in
/// the content rect (safe area minus the margins that keep clear of the Next tab).
final class KitFreeViewController: UIViewController {
  private let heading: String
  private let build: (KitFreeViewController) -> Void
  private let place: (KitFreeViewController, CGRect) -> Void
  private let titleLabel = UILabel()
  var observers: [NSObjectProtocol] = []
  var retained: [AnyObject] = []

  init(_ heading: String, build: @escaping (KitFreeViewController) -> Void,
       place: @escaping (KitFreeViewController, CGRect) -> Void) {
    self.heading = heading
    self.build = build
    self.place = place
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError() }

  deinit { observers.forEach(NotificationCenter.default.removeObserver) }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    titleLabel.text = heading
    titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
    titleLabel.textColor = .secondaryLabel
    view.addSubview(titleLabel)
    build(self)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let inset = view.safeAreaInsets
    let content = CGRect(x: inset.left + 24, y: inset.top + 40, width: view.bounds.width - inset.left - inset.right - 48,
                         height: view.bounds.height - inset.top - inset.bottom - 48)
    titleLabel.frame = CGRect(x: content.minX, y: inset.top + 8, width: content.width, height: 20)
    place(self, content)
  }

  /// The region id the keyboard's frame is marked as while it shows, once `marksKeyboard()` runs.
  var keyboardID: String? {
    didSet {
      if let oldValue, oldValue != keyboardID { Coverage.mark(rect: nil, oldValue) }
      if let keyboardID { Coverage.mark(rect: keyboardFrame, keyboardID) }
    }
  }

  private var keyboardFrame: CGRect?

  /// Marks the keyboard's frame as `keyboardID` while it shows.
  func marksKeyboard() {
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: UIResponder.keyboardDidChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
      let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
      MainActor.assumeIsolated {
        let screen = UIScreen.main.bounds
        self?.keyboardFrame = frame.flatMap { $0.intersects(screen) && $0.height > 0 ? $0.intersection(screen) : nil }
        if let id = self?.keyboardID { Coverage.mark(rect: self?.keyboardFrame, id) }
      }
    })
    observers.append(center.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.keyboardFrame = nil
        if let id = self?.keyboardID { Coverage.mark(rect: nil, id) }
      }
    })
  }
}

extension UIViewController {
  /// The first descendant view of this controller with accessibility identifier `id`.
  func sampleView(_ id: String) -> UIView? { UIKitKit.find(id, in: view) }
}

extension UIView {
  /// Sets the accessibility identifier, so states can find the view again, and returns the view.
  func tagged(_ id: String) -> Self {
    accessibilityIdentifier = id
    return self
  }
}

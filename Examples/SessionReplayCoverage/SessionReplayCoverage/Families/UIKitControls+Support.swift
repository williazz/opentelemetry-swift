/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

/// Helpers shared by the UIKit text, controls, collections and images families.
@MainActor
enum KitA {
  enum Backdrop { case none, dark, photo, color(UIColor) }

  static let photo: UIImage = UIImage(named: "sample-photo.jpg") ?? UIImage(systemName: "photo")!
  static let fixedDate = Date(timeIntervalSince1970: 1_780_000_000)
  static let locale = Locale(identifier: "en_US")
  static let utc = TimeZone(identifier: "UTC")!

  /// A grid sample whose view sits centred at its intrinsic size (or stretched across with
  /// `fill`) on an optional backdrop; the region is the view itself, not the tile.
  static func hug(_ id: String, _ caption: String, height: CGFloat = 50, full: Bool = false, backdrop: Backdrop = .none,
                  fill: Bool = false, _ make: @escaping @MainActor () -> UIView) -> Sample {
    Sample(id: id, caption: caption, width: full ? .full : .half, height: height, marksView: false) {
      wrap(make(), id: id, backdrop: backdrop, fill: fill)
    }
  }

  /// A grid sample whose view fills the tile and is the region.
  static func tile(_ id: String, _ caption: String, height: CGFloat = 110, full: Bool = false,
                   _ make: @escaping @MainActor () -> UIView) -> Sample {
    Sample(id: id, caption: caption, width: full ? .full : .half, height: height, make: make)
  }

  static func wrap(_ inner: UIView, id: String?, backdrop: Backdrop = .none, fill: Bool = false) -> UIView {
    let box = UIView()
    var pad: CGFloat = 12
    switch backdrop {
    case .none: pad = 0
    case .dark:
      box.backgroundColor = .black
      box.overrideUserInterfaceStyle = .dark
      box.layer.cornerRadius = 10
    case .photo:
      let image = UIImageView(image: photo)
      image.contentMode = .scaleAspectFill
      image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      box.addSubview(image)
      box.layer.cornerRadius = 10
      box.clipsToBounds = true
    case let .color(color):
      box.backgroundColor = color
      box.layer.cornerRadius = 10
    }
    inner.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(inner)
    var constraints = [inner.centerYAnchor.constraint(equalTo: box.centerYAnchor),
                       inner.topAnchor.constraint(greaterThanOrEqualTo: box.topAnchor)]
    if fill {
      constraints += [inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: pad),
                      inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -pad)]
    } else {
      constraints += [inner.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                      inner.leadingAnchor.constraint(greaterThanOrEqualTo: box.leadingAnchor, constant: pad)]
    }
    NSLayoutConstraint.activate(constraints)
    if let id { inner.coverage(id) }
    return box
  }

  static func label(_ text: String, size: CGFloat = 15, color: UIColor = .label) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = .systemFont(ofSize: size)
    label.textColor = color
    return label
  }

  static func symbol(_ name: String, _ config: UIImage.SymbolConfiguration? = nil) -> UIImage {
    let image = UIImage(systemName: name) ?? UIImage(systemName: "questionmark.square")!
    return config.map { image.applyingSymbolConfiguration($0) ?? image } ?? image
  }

  /// Finds a view by accessibility identifier, or the first of a type, under `root`.
  static func find<T: UIView>(_ type: T.Type, in root: UIView, id: String? = nil) -> T? {
    if let match = root as? T, id == nil || root.accessibilityIdentifier == id { return match }
    for sub in root.subviews { if let found = find(type, in: sub, id: id) { return found } }
    return nil
  }

  /// Finds the first visible view in the app's windows (not the tour overlay) whose class name
  /// contains one of `names`.
  static func findSystemView(_ names: [String]) -> UIView? {
    func search(_ view: UIView) -> UIView? {
      if view.isHidden || view.alpha < 0.01 { return nil }
      let className = NSStringFromClass(type(of: view))
      if names.contains(where: { className.contains($0) }) { return view }
      for sub in view.subviews { if let found = search(sub) { return found } }
      return nil
    }
    for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
      for window in scene.windows where !(window is TourOverlayWindow) && !window.isHidden {
        if let found = search(window) { return found }
      }
    }
    return nil
  }

  /// Marks the view `find` returns once it appears, polling for a few seconds, for system UI a
  /// gesture opens such as menus and pickers.
  static func markWhenShown(_ id: String, after delay: Double = 0.6, seconds: Double = 4.5, occludes: Bool = true,
                            _ find: @escaping @MainActor () -> UIView?) {
    var remaining = Int(seconds / 0.2)
    func tick() {
      if let view = find() {
        Coverage.mark(view, id)
        if occludes { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { unmarkCovered(by: view, except: [id]) } }
        return
      }
      remaining -= 1
      guard remaining > 0 else { return }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { tick() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { tick() }
  }

  /// Drops the regions mostly hidden behind `view`, such as samples under a sheet, so the
  /// ground truth lists only what is on screen.
  static func unmarkCovered(by view: UIView, except: Set<String>) {
    guard let window = view.window else { return }
    unmarkCovered(by: window.convert(view.convert(view.bounds, to: window), to: nil), except: except)
  }

  static func unmarkCovered(by rect: CGRect, except: Set<String>) {
    for region in Coverage.regions() where !except.contains(region.id) && !isSystemRegion(region.id) {
      let overlap = region.frame.intersection(rect)
      guard !overlap.isNull, region.frame.width > 0, region.frame.height > 0 else { continue }
      if overlap.width * overlap.height > 0.5 * region.frame.width * region.frame.height { unmark(region.id) }
    }
  }

  private static func isSystemRegion(_ id: String) -> Bool {
    id.contains("keyboard") || id.hasPrefix("UIInputView") || id.hasSuffix("#menu") || id.hasSuffix("#sheet")
  }

  /// The open context menu's platter: the largest view of a menu class that is not full screen.
  static func findMenuPlatter() -> UIView? {
    var best: UIView?
    let screen = UIScreen.main.bounds
    func search(_ view: UIView) {
      if view.isHidden || view.alpha < 0.01 { return }
      if NSStringFromClass(type(of: view)).contains("ContextMenu"), let window = view.window {
        let frame = view.convert(view.bounds, to: window)
        let area = frame.width * frame.height
        if frame.height >= 60, area < 0.6 * screen.width * screen.height,
           area > (best.map { $0.bounds.width * $0.bounds.height } ?? 0) { best = view }
      }
      view.subviews.forEach(search)
    }
    for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
      for window in scene.windows where !(window is TourOverlayWindow) && !window.isHidden { search(window) }
    }
    return best
  }

  /// Drops `id`'s region: a view never in a window is never visible.
  static func unmark(_ id: String) { Coverage.mark(UIView(), id) }

  /// Marks a reusable cell as `id`, moving the region off it when it is reused for another item.
  static func markCell(_ cell: UIView, _ id: String?) {
    if let old = cell.accessibilityIdentifier, old != id { unmark(old) }
    cell.accessibilityIdentifier = id
    if let id { cell.coverage(id) }
  }

  static var presenter: UIViewController { Tour.shared.container }

  /// Presents `controller` from the tour's root after dismissing whatever is up, and marks it.
  static func present(_ controller: UIViewController, _ id: String, configure: ((UIViewController) -> Void)? = nil) {
    let root = presenter
    let show = {
      configure?(controller)
      root.present(controller, animated: true) { unmarkCovered(by: controller.view, except: [id]) }
      controller.view.coverage(id)
    }
    if root.presentedViewController != nil { root.dismiss(animated: false) { show() } } else { show() }
  }

  static func dismissPresented() {
    if presenter.presentedViewController != nil { presenter.dismiss(animated: false) }
  }

  /// Marks the software keyboard's frame as `id` while it is up.
  static func markKeyboard(_ id: String) { KeyboardRegion.shared.track(id) }
}

@MainActor
final class KeyboardRegion {
  static let shared = KeyboardRegion()
  private var ids: Set<String> = []
  private var frame: CGRect?
  private var observers: [NSObjectProtocol] = []

  private init() {
    let center = NotificationCenter.default
    for name in [UIResponder.keyboardDidShowNotification, UIResponder.keyboardDidChangeFrameNotification] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
        let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        MainActor.assumeIsolated { KeyboardRegion.shared.update(end) }
      })
    }
    observers.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated { KeyboardRegion.shared.update(nil) }
    })
  }

  func track(_ id: String) {
    for old in ids where old != id { Coverage.mark(rect: nil, old) }
    ids = [id]
    if let frame { mark(frame) }
  }

  private func mark(_ frame: CGRect) {
    for id in ids { Coverage.mark(rect: frame, id) }
    KitA.unmarkCovered(by: frame, except: ids)
  }

  private func update(_ end: CGRect?) {
    let screen = UIScreen.main.bounds
    if let end, end.intersects(screen), end.height > 0 { frame = end.intersection(screen) } else { frame = nil }
    if let frame { mark(frame) } else { for id in ids { Coverage.mark(rect: nil, id) } }
  }
}

/// A screen with views placed at fixed screen frames, for states whose gesture taps a known point.
final class KitACanvasController: UIViewController {
  struct Item {
    let id: String
    let caption: String
    let frame: CGRect
    var fill = false
    let make: @MainActor () -> UIView
  }

  private let heading: String
  private let items: [Item]

  init(_ heading: String, _ items: [Item]) {
    self.heading = heading
    self.items = items
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let title = KitA.label(heading, size: 15, color: .secondaryLabel)
    title.font = .systemFont(ofSize: 15, weight: .semibold)
    title.frame = CGRect(x: 24, y: 70, width: 392, height: 20)
    view.addSubview(title)
    for item in items {
      let box = KitA.wrap(item.make(), id: item.id, fill: item.fill)
      box.frame = item.frame
      view.addSubview(box)
      let caption = KitA.label(item.caption, size: 11, color: .secondaryLabel)
      caption.frame = CGRect(x: item.frame.minX, y: item.frame.maxY + 4, width: item.frame.width, height: 14)
      view.addSubview(caption)
    }
  }
}

extension KitACanvasController.Item {
  /// The item's centre in screen points, where a gesture taps it.
  var center: CoverageGesture { .tap(x: Double(frame.midX), y: Double(frame.midY)) }
}

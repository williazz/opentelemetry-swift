/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

/// Plays the catalog's screens in order. A tap on the Next tab, a small grey tab at the left edge
/// in its own window above everything, enters the next state, or the next screen after a screen's
/// last state. The eval scenario taps it at `Tour.nextTabCenter`.
@MainActor
final class Tour {
  static let shared = Tour()

  /// Where the scenario taps to advance, in portrait screen points.
  static var nextTabCenter: CGPoint {
    let bounds = UIScreen.main.bounds
    return CGPoint(x: 9, y: (bounds.height / 2).rounded())
  }

  let container = TourContainerViewController()
  var allowedOrientations: UIInterfaceOrientationMask = .portrait
  private var entries: [(family: String, screen: CoverageScreen)] = []
  private var screenIndex = -1
  private var stateIndex = 0
  private var token = 0
  private var overlay: TourOverlayWindow?
  private weak var scene: UIWindowScene?
  private var current: UIViewController?

  func start(in scene: UIWindowScene, window: UIWindow) {
    self.scene = scene
    entries = Catalog.screens(matching: CoverageSettings.tour)
    Coverage.emitCatalog()
    let overlay = TourOverlayWindow(windowScene: scene)
    overlay.onNext = { [weak self] in self?.advance() }
    overlay.isHidden = false
    self.overlay = overlay
    showScreen(0)
    if let seconds = CoverageSettings.autoAdvance {
      Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated { Tour.shared.advance() } }
    }
  }

  func advance() {
    guard screenIndex >= 0, screenIndex < entries.count else { return }
    if stateIndex + 1 < entries[screenIndex].screen.states.count {
      enterState(stateIndex + 1)
    } else {
      showScreen(screenIndex + 1)
    }
  }

  private func showScreen(_ index: Int) {
    if container.presentedViewController != nil { container.dismiss(animated: false) }
    resetTraits()
    Coverage.reset()
    overlay?.outline([])
    screenIndex = index
    let controller: UIViewController
    if index < entries.count {
      controller = entries[index].screen.make()
    } else {
      controller = TourDoneViewController()
    }
    current = controller
    container.show(controller)
    if index < entries.count { enterState(0) }
  }

  private func enterState(_ index: Int) {
    stateIndex = index
    token += 1
    let mine = token
    let entry = entries[screenIndex]
    let state = entry.screen.states[index]
    if let current { state.enter?(current) }
    Coverage.emit(screen: entry.screen.id, family: entry.family, state: state.name, stateIndex: index, phase: "enter")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
      guard let self, self.token == mine else { return }
      Coverage.emit(screen: entry.screen.id, family: entry.family, state: state.name, stateIndex: index, phase: "settled")
      self.overlay?.outline(Coverage.regions())
    }
  }

  /// Puts the window's appearance, size class overrides and orientation back between screens.
  private func resetTraits() {
    guard let window = container.view.window else { return }
    window.overrideUserInterfaceStyle = .unspecified
    window.traitOverrides.remove(UITraitPreferredContentSizeCategory.self)
    window.traitOverrides.remove(UITraitLayoutDirection.self)
    if allowedOrientations != .portrait {
      allowedOrientations = .portrait
      scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
      container.setNeedsUpdateOfSupportedInterfaceOrientations()
      overlay?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
  }

  /// Rotates the app, for the orientation screens.
  func rotate(to orientation: UIInterfaceOrientationMask) {
    allowedOrientations = orientation
    container.setNeedsUpdateOfSupportedInterfaceOrientations()
    overlay?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    scene?.requestGeometryUpdate(.iOS(interfaceOrientations: orientation))
  }
}

final class TourContainerViewController: UIViewController {
  private var child: UIViewController?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
  }

  func show(_ controller: UIViewController) {
    if let child {
      child.willMove(toParent: nil)
      child.view.removeFromSuperview()
      child.removeFromParent()
    }
    addChild(controller)
    controller.view.frame = view.bounds
    controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(controller.view)
    controller.didMove(toParent: self)
    child = controller
    setNeedsStatusBarAppearanceUpdate()
  }

  override var childForStatusBarStyle: UIViewController? { child }
  override var childForStatusBarHidden: UIViewController? { child }
  override var childForHomeIndicatorAutoHidden: UIViewController? { child }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { Tour.shared.allowedOrientations }
}

/// The Next tab's window: it takes touches only on the tab and passes the rest to the app.
final class TourOverlayWindow: UIWindow {
  var onNext: (() -> Void)?
  private let tab = UIButton(type: .custom)
  private let outlines = UIView()

  override init(windowScene: UIWindowScene) {
    super.init(windowScene: windowScene)
    windowLevel = .alert + 100
    backgroundColor = .clear
    let root = TourOverlayRootViewController()
    root.view.backgroundColor = .clear
    rootViewController = root
    outlines.isUserInteractionEnabled = false
    outlines.frame = root.view.bounds
    outlines.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    root.view.addSubview(outlines)
    tab.backgroundColor = UIColor(white: 0.55, alpha: 0.85)
    tab.layer.cornerRadius = 6
    tab.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
    tab.accessibilityIdentifier = "coverage.next"
    tab.addAction(UIAction { [weak self] _ in self?.onNext?() }, for: .touchUpInside)
    root.view.addSubview(tab)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    let center = Tour.nextTabCenter
    tab.frame = CGRect(x: 0, y: center.y - 36, width: 18, height: 72)
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    tab.frame.insetBy(dx: -6, dy: -6).contains(point) ? tab : nil
  }

  /// Outlines each region in orange with its id, only with `COVERAGE_DEBUG=1`.
  func outline(_ regions: [(id: String, frame: CGRect)]) {
    guard CoverageSettings.outlinesRegions else { return }
    outlines.subviews.forEach { $0.removeFromSuperview() }
    for region in regions {
      let box = UIView(frame: region.frame)
      box.layer.borderColor = UIColor.orange.cgColor
      box.layer.borderWidth = 1
      let label = UILabel()
      label.text = region.id
      label.font = .systemFont(ofSize: 8)
      label.textColor = .orange
      label.sizeToFit()
      box.addSubview(label)
      outlines.addSubview(box)
    }
  }
}

final class TourOverlayRootViewController: UIViewController {
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { Tour.shared.allowedOrientations }
}

final class TourDoneViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let label = UILabel()
    label.text = "Tour complete"
    label.font = .preferredFont(forTextStyle: .title2)
    label.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(label)
    NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                 label.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
  }
}

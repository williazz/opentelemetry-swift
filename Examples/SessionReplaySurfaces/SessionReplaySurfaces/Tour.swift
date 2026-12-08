/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

/// One screen of the tour: an id the scenario and scorer name, and the view controller showing it.
struct SurfaceScreen {
  let id: String
  let title: String
  let make: () -> UIViewController
}

/// Shows each surface screen in turn under a title bar. Next (bottom right) or `SURFACES_AUTO`
/// advances; after the last screen the tour starts over.
final class TourViewController: UIViewController {
  static let screens: [SurfaceScreen] = [
    SurfaceScreen(id: "map.uikit", title: "MKMapView") { MapScreen() },
    SurfaceScreen(id: "map.swiftui", title: "SwiftUI Map") { SwiftUIMapScreen.make() },
    SurfaceScreen(id: "video.layer", title: "AVPlayerLayer") { PlayerLayerScreen() },
    SurfaceScreen(id: "video.avkit", title: "AVPlayerViewController") { PlayerControllerScreen() },
    SurfaceScreen(id: "metal", title: "MTKView") { MetalScreen() },
    SurfaceScreen(id: "sprite", title: "SpriteKit") { SpriteScreen() },
    SurfaceScreen(id: "scene", title: "SceneKit") { SceneScreen() },
    SurfaceScreen(id: "opengl", title: "OpenGL ES") { OpenGLScreen() },
    SurfaceScreen(id: "draw", title: "draw(_:)") { DrawScreen() },
  ]

  private let titleLabel = UILabel()
  private let nextButton = UIButton(type: .system)
  private let content = UIView()
  private var screens: [SurfaceScreen] = []
  private var index = -1
  private var current: UIViewController?
  private var timer: Timer?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let tour = Settings.tour
    screens = tour.isEmpty ? Self.screens : Self.screens.filter { screen in tour.contains { screen.id.hasPrefix($0) } }

    titleLabel.font = .boldSystemFont(ofSize: 22)
    titleLabel.textAlignment = .center
    nextButton.setTitle("Next", for: .normal)
    nextButton.titleLabel?.font = .boldSystemFont(ofSize: 18)
    nextButton.backgroundColor = .systemBlue
    nextButton.setTitleColor(.white, for: .normal)
    nextButton.layer.cornerRadius = 22
    nextButton.addTarget(self, action: #selector(advance), for: .touchUpInside)
    for subview in [content, titleLabel, nextButton] {
      subview.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(subview)
    }
    let guide = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      titleLabel.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
      titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      titleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      titleLabel.heightAnchor.constraint(equalToConstant: 36),
      content.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
      content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      content.bottomAnchor.constraint(equalTo: nextButton.topAnchor, constant: -12),
      nextButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
      nextButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -8),
      nextButton.widthAnchor.constraint(equalToConstant: 120),
      nextButton.heightAnchor.constraint(equalToConstant: 44),
    ])
    advance()
    if let seconds = Settings.autoAdvance {
      timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in self?.advance() }
    }
  }

  @objc private func advance() {
    guard !screens.isEmpty else { return }
    index = (index + 1) % screens.count
    let screen = screens[index]
    current?.willMove(toParent: nil)
    current?.view.removeFromSuperview()
    current?.removeFromParent()
    let controller = screen.make()
    addChild(controller)
    controller.view.frame = content.bounds
    controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    content.addSubview(controller.view)
    controller.didMove(toParent: self)
    current = controller
    titleLabel.text = screen.title
    print("SURFACES_SCREEN \(screen.id) \(Int(Date().timeIntervalSince1970 * 1000))")
  }
}

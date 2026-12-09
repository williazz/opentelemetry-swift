/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AVFoundation
import AVKit
import GLKit
import MapKit
import MetalKit
import SceneKit
import SpriteKit
import SwiftUI
import UIKit

private let sampleVideo = Bundle.main.url(forResource: "sample-video", withExtension: "mp4")!

/// Places the map screens fly between, every 2.5 s.
let mapStops: [(CLLocationCoordinate2D, Double)] = [
  (CLLocationCoordinate2D(latitude: 48.8584, longitude: 2.2945), 0.03),
  (CLLocationCoordinate2D(latitude: 48.8606, longitude: 2.3376), 0.02),
  (CLLocationCoordinate2D(latitude: 48.8530, longitude: 2.3499), 0.05),
  (CLLocationCoordinate2D(latitude: 48.8738, longitude: 2.2950), 0.012),
]

final class MapScreen: UIViewController {
  private let map = MKMapView()
  private var stop = 0
  private var timer: Timer?

  override func loadView() { view = map }

  override func viewDidLoad() {
    super.viewDidLoad()
    let pin = MKPointAnnotation()
    pin.coordinate = mapStops[0].0
    pin.title = "Eiffel Tower"
    map.addAnnotation(pin)
    move(animated: false)
    timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in self?.move(animated: true) }
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    timer?.invalidate()
  }

  private func move(animated: Bool) {
    let (center, span) = mapStops[stop % mapStops.count]
    stop += 1
    map.setRegion(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)), animated: animated)
  }
}

enum SwiftUIMapScreen {
  static func make() -> UIViewController { UIHostingController(rootView: SwiftUIMapView()) }
}

struct SwiftUIMapView: View {
  @State private var position = MapCameraPosition.region(MKCoordinateRegion(center: mapStops[1].0,
                                                                              span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
  @State private var stop = 1
  private let timer = Timer.publish(every: 2.5, on: .main, in: .common).autoconnect()

  var body: some View {
    Map(position: $position) {
      Marker("Louvre", coordinate: mapStops[1].0)
    }
    .onReceive(timer) { _ in
      stop += 1
      let (center, span) = mapStops[stop % mapStops.count]
      withAnimation {
        position = .region(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
      }
    }
  }
}

/// A looping player for the bundled sample video.
private func loopingPlayer() -> (AVQueuePlayer, AVPlayerLooper) {
  let player = AVQueuePlayer()
  player.isMuted = true
  let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: sampleVideo))
  return (player, looper)
}

final class PlayerLayerScreen: UIViewController {
  private let (player, looper) = loopingPlayer()
  private let playerLayer = AVPlayerLayer()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    playerLayer.player = player
    playerLayer.videoGravity = .resizeAspect
    view.layer.addSublayer(playerLayer)
    player.play()
    _ = looper
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    playerLayer.frame = view.bounds.insetBy(dx: 0, dy: 80)
  }
}

final class PlayerControllerScreen: UIViewController {
  private let (player, looper) = loopingPlayer()
  private let controller = AVPlayerViewController()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    controller.player = player
    addChild(controller)
    controller.view.frame = view.bounds.insetBy(dx: 16, dy: 120)
    controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(controller.view)
    controller.didMove(toParent: self)
    player.play()
    _ = looper
  }
}

/// Draws a scrolling colour gradient with a moving white bar each frame, by copying a CPU-filled
/// texture into the drawable, so the screen needs no shaders.
final class MetalScreen: UIViewController, MTKViewDelegate {
  private var metalView: MTKView!
  private var queue: MTLCommandQueue?
  private var texture: MTLTexture?
  private var frame = 0

  override func loadView() {
    let device = MTLCreateSystemDefaultDevice()
    metalView = MTKView(frame: .zero, device: device)
    metalView.framebufferOnly = false
    metalView.colorPixelFormat = .bgra8Unorm
    metalView.preferredFramesPerSecond = 30
    metalView.autoResizeDrawable = false
    metalView.drawableSize = CGSize(width: 220, height: 400)
    metalView.delegate = self
    queue = device?.makeCommandQueue()
    view = metalView
  }

  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { texture = nil }

  func draw(in view: MTKView) {
    guard let device = view.device, let drawable = view.currentDrawable, let queue,
          let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else { return }
    let width = drawable.texture.width, height = drawable.texture.height
    if texture?.width != width || texture?.height != height {
      let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
      texture = device.makeTexture(descriptor: descriptor)
    }
    guard let texture else { return }
    frame += 1
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    let bar = (frame * 3) % max(1, height)
    for y in 0..<height {
      let inBar = abs(y - bar) < 12
      let hue = (y * 2 + frame * 4) % 512
      for x in stride(from: 0, to: width, by: 1) {
        let i = (y * width + x) * 4
        if inBar {
          pixels[i] = 255; pixels[i + 1] = 255; pixels[i + 2] = 255
        } else {
          pixels[i] = UInt8(min(255, hue / 2))
          pixels[i + 1] = UInt8((x * 255) / max(1, width))
          pixels[i + 2] = UInt8(255 - min(255, hue / 2))
        }
      }
    }
    texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4)
    blit.copy(from: texture, to: drawable.texture)
    blit.endEncoding()
    buffer.present(drawable)
    buffer.commit()
  }
}

final class SpriteScreen: UIViewController {
  override func loadView() {
    let skView = SKView()
    let scene = SKScene(size: CGSize(width: 400, height: 700))
    scene.scaleMode = .resizeFill
    scene.backgroundColor = .systemTeal
    for index in 0..<6 {
      let node = SKShapeNode(circleOfRadius: 30 + CGFloat(index) * 6)
      node.fillColor = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple][index]
      node.position = CGPoint(x: 60 + index * 50, y: 120 + index * 80)
      node.run(.repeatForever(.sequence([.moveBy(x: 120, y: 60, duration: 1.2), .moveBy(x: -120, y: -60, duration: 1.2)])))
      scene.addChild(node)
    }
    let label = SKLabelNode(text: "SpriteKit")
    label.fontSize = 40
    label.position = CGPoint(x: 200, y: 600)
    scene.addChild(label)
    skView.presentScene(scene)
    view = skView
  }
}

final class SceneScreen: UIViewController {
  override func loadView() {
    let scnView = SCNView()
    let scene = SCNScene()
    let box = SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0.1))
    box.geometry?.firstMaterial?.diffuse.contents = UIColor.systemOrange
    box.runAction(.repeatForever(.rotateBy(x: 1, y: 2, z: 0, duration: 3)))
    scene.rootNode.addChildNode(box)
    let camera = SCNNode()
    camera.camera = SCNCamera()
    camera.position = SCNVector3(0, 0, 4)
    scene.rootNode.addChildNode(camera)
    scnView.scene = scene
    scnView.autoenablesDefaultLighting = true
    scnView.backgroundColor = .darkGray
    scnView.isPlaying = true
    view = scnView
  }
}

final class OpenGLScreen: UIViewController, GLKViewDelegate {
  private var glView: GLKView!
  private var link: CADisplayLink?
  private var frame = 0

  override func loadView() {
    let context = EAGLContext(api: .openGLES2)!
    glView = GLKView(frame: .zero, context: context)
    glView.delegate = self
    view = glView
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    link = CADisplayLink(target: self, selector: #selector(tick))
    link?.preferredFramesPerSecond = 30
    link?.add(to: .main, forMode: .common)
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    link?.invalidate()
  }

  @objc private func tick() { glView.display() }

  func glkView(_ view: GLKView, drawIn rect: CGRect) {
    frame += 1
    let phase = Float(frame % 120) / 120
    glClearColor(phase, 0.4, 1 - phase, 1)
    glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
  }
}

/// A bar chart drawn with Core Graphics in `draw(_:)`, redrawn twice a second.
final class ChartView: UIView {
  var values: [CGFloat] = [0.3, 0.8, 0.5, 0.9, 0.2, 0.6]

  override func draw(_ rect: CGRect) {
    UIColor.white.setFill()
    UIRectFill(bounds)
    let width = bounds.width / CGFloat(values.count)
    for (index, value) in values.enumerated() {
      let bar = CGRect(x: CGFloat(index) * width + 8, y: bounds.height * (1 - value), width: width - 16, height: bounds.height * value - 24)
      [UIColor.systemBlue, .systemOrange, .systemTeal][index % 3].setFill()
      UIBezierPath(roundedRect: bar, cornerRadius: 6).fill()
      ("Q\(index + 1)" as NSString).draw(at: CGPoint(x: bar.minX + 4, y: bounds.height - 20),
                                         withAttributes: [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.darkGray])
    }
  }
}

final class DrawScreen: UIViewController {
  private let chart = ChartView()
  private var timer: Timer?

  override func loadView() {
    view = UIView()
    view.backgroundColor = .systemBackground
    chart.frame = CGRect(x: 20, y: 40, width: 360, height: 420)
    chart.autoresizingMask = [.flexibleWidth]
    view.addSubview(chart)
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      guard let self else { return }
      chart.values = chart.values.map { _ in CGFloat.random(in: 0.15...0.95) }
      chart.setNeedsDisplay()
    }
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    timer?.invalidate()
  }
}

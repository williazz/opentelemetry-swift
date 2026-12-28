/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Flutter
import SessionReplay
import UIKit

/// Receives the Dart walk's wireframes and supplies them to `SessionReplay` as the Flutter view's
/// embedded content. Replies with bit 1 set while a running replay walks the view, so the Dart
/// side slows down when nothing records, and bit 2 while it sends image content, so the Dart side
/// reads image pixels only then.
public final class OpenTelemetrySessionReplayPlugin: NSObject, FlutterPlugin {
  static let channelName = "io.opentelemetry.sessionreplay/frames"
  static let imageChannelName = "io.opentelemetry.sessionreplay/images"
  /// The most images kept for image wireframes; past it the cache starts over.
  static let maximumImages = 512
  /// How long the view may go unwalked before the Dart side slows down: a few native walks at
  /// their longest interval.
  static let observedWindow: TimeInterval = 5

  private weak var registrar: FlutterPluginRegistrar?
  private var channels: [FlutterBasicMessageChannel] = []
  private var images: [UInt32: UIImage] = [:]
  private var content: ReplayEmbeddedContent?
  private weak var host: UIView?
  private var attached: TimeInterval = 0

  init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = OpenTelemetrySessionReplayPlugin(registrar: registrar)
    let frames = FlutterBasicMessageChannel(name: channelName, binaryMessenger: registrar.messenger(),
                                            codec: FlutterBinaryCodec.sharedInstance())
    frames.setMessageHandler { [weak plugin] message, reply in
      MainActor.assumeIsolated { reply(plugin?.receive(message as? Data) ?? Data([0])) }
    }
    let images = FlutterBasicMessageChannel(name: imageChannelName, binaryMessenger: registrar.messenger(),
                                            codec: FlutterBinaryCodec.sharedInstance())
    images.setMessageHandler { [weak plugin] message, reply in
      MainActor.assumeIsolated { plugin?.receiveImage(message as? Data) }
      reply(nil)
    }
    plugin.channels = [frames, images]
    registrar.publish(plugin)
  }

  @MainActor
  func receive(_ message: Data?) -> Data {
    let start = Self.uptime()
    guard let message, let capture = try? FlutterReplayDecoder.decode(message),
          let host = registrar?.viewController?.viewIfLoaded else { return Data([0]) }
    let content = content ?? ReplayEmbeddedContent()
    self.content = content
    if self.host !== host || host.sessionReplayContent !== content {
      host.sessionReplayContent = content
      self.host = host
      attached = start
    }
    let decodeMicros = Int(((Self.uptime() - start) * 1_000_000).rounded())
    let wireframeImages = capture.imageRefs.compactMapValues { images[$0] }
    content.update(capture.wireframes, images: wireframeImages, screen: capture.screen,
                   mainThreadMicros: capture.walkMicros + decodeMicros)
    let observed = content.wasWalked(within: Self.observedWindow) || start - attached < Self.observedWindow
    return Data([(observed ? 1 : 0) | (content.capturesImages ? 2 : 0)])
  }

  /// Keeps an image the Dart side downscaled and read back, for image wireframes that name it.
  @MainActor
  func receiveImage(_ message: Data?) {
    guard let message, let image = try? FlutterReplayDecoder.image(message),
          let provider = CGDataProvider(data: image.rgba as CFData),
          let cgImage = CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
                                decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
    if images.count >= Self.maximumImages { images.removeAll(keepingCapacity: true) }
    images[image.id] = UIImage(cgImage: cgImage)
  }

  static func uptime() -> TimeInterval {
    Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
  }
}

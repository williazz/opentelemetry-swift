/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import Foundation
  import QuartzCore
  import SessionReplay
  import UIKit

  /// Receives the wireframes the Kotlin `opentelemetry-session-replay-compose` library walks from a
  /// Compose Multiplatform layout tree and supplies them to `SessionReplay` as the embedded content
  /// of the view that holds Compose's Metal layer, which the view walk otherwise sees as an opaque
  /// layer with nothing to draw.
  ///
  /// The Kotlin side posts ``frameNotification`` with the `ComposeUIViewController`'s view as its
  /// object and ReplayCodec v1 bytes under `data` in its user info, and reads the reply status from
  /// the `reply` dictionary: bit 1 while a running replay walks the host, so Kotlin slows down when
  /// nothing records, and bit 2 while replay sends image content, so Kotlin draws images only then.
  /// Image pixels arrive in ``imageNotification`` before the frame that names them.
  @MainActor
  public enum ComposeSessionReplay {
    public static let frameNotification = Notification.Name("io.opentelemetry.sessionreplay.compose.frame")
    public static let imageNotification = Notification.Name("io.opentelemetry.sessionreplay.compose.image")
    /// The most images kept for image wireframes; past it the cache starts over, as Kotlin's does.
    static let maximumImages = 512
    /// How long the host may go unwalked before Kotlin slows down: a few native walks at their
    /// longest interval.
    static let observedWindow: TimeInterval = 5

    private static var observers: [NSObjectProtocol] = []
    private static var images: [UInt32: UIImage] = [:]
    private static var content: ReplayEmbeddedContent?
    private static weak var host: UIView?
    private static var attached: TimeInterval = 0

    /// Starts receiving Compose wireframes. Call it once, on the main thread, before the first
    /// Compose view appears; later calls do nothing.
    public static func install() {
      guard observers.isEmpty else { return }
      let center = NotificationCenter.default
      observers.append(center.addObserver(forName: frameNotification, object: nil, queue: nil) { note in
        let data = note.userInfo?["data"] as? Data
        // Posted and delivered synchronously on the main thread, so both stay on it.
        nonisolated(unsafe) let reply = note.userInfo?["reply"] as? NSMutableDictionary
        nonisolated(unsafe) let container = note.object as? UIView
        MainActor.assumeIsolated {
          reply?["status"] = NSNumber(value: receive(data, in: container))
        }
      })
      observers.append(center.addObserver(forName: imageNotification, object: nil, queue: nil) { note in
        let data = note.userInfo?["data"] as? Data
        MainActor.assumeIsolated { receiveImage(data) }
      })
    }

    /// Decodes one capture and supplies it as the content of the Metal-backed view in `container`.
    /// Returns the status bits Kotlin reads.
    static func receive(_ data: Data?, in container: UIView?) -> UInt8 {
      let start = ProcessInfo.processInfo.systemUptime
      guard let data, let container, let capture = try? FlutterReplayDecoder.decode(data),
            let host = renderingView(in: container) else { return 0 }
      let content = content ?? ReplayEmbeddedContent()
      self.content = content
      if self.host !== host || host.sessionReplayContent !== content {
        self.host?.sessionReplayContent = nil
        host.sessionReplayContent = content
        self.host = host
        attached = start
      }
      let decodeMicros = Int(((ProcessInfo.processInfo.systemUptime - start) * 1_000_000).rounded())
      content.update(capture.wireframes, images: capture.imageRefs.compactMapValues { images[$0] }, screen: capture.screen,
                     mainThreadMicros: capture.walkMicros + decodeMicros)
      let observed = content.wasWalked(within: observedWindow) || start - attached < observedWindow
      return (observed ? 1 : 0) | (content.capturesImages ? 2 : 0)
    }

    /// Keeps an image Kotlin drew and downscaled, for image wireframes that name it.
    static func receiveImage(_ data: Data?) {
      guard let data, let image = try? FlutterReplayDecoder.image(data),
            let provider = CGDataProvider(data: image.rgba as CFData),
            let cgImage = CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
      else { return }
      if images.count >= maximumImages { images.removeAll(keepingCapacity: true) }
      images[image.id] = UIImage(cgImage: cgImage)
    }

    static func image(_ id: UInt32) -> UIImage? {
      images[id]
    }

    /// The view Compose renders into: the first view, breadth first from `container`, whose layer
    /// is Metal's or Compose's own IOSurface-backed `CMPMetalLayer`.
    static func renderingView(in container: UIView) -> UIView? {
      if let host, host.isDescendant(of: container) { return host }
      var queue: [UIView] = [container]
      var index = 0
      while index < queue.count, index < 256 {
        let view = queue[index]
        index += 1
        if view.layer is CAMetalLayer || NSStringFromClass(type(of: view.layer)) == "CMPMetalLayer" { return view }
        queue.append(contentsOf: view.subviews)
      }
      return nil
    }
  }
#endif

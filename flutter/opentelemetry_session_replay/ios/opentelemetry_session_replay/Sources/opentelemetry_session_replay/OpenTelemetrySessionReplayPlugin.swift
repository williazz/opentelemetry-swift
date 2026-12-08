/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Flutter
import SessionReplay
import UIKit

/// Receives the Dart walk's wireframes and supplies them to `SessionReplay` as the Flutter view's
/// embedded content. Replies 1 while a running replay walks the view, so the Dart side slows down
/// when nothing records.
public final class OpenTelemetrySessionReplayPlugin: NSObject, FlutterPlugin {
  static let channelName = "io.opentelemetry.sessionreplay/frames"
  /// How long the view may go unwalked before the Dart side slows down: a few native walks at
  /// their longest interval.
  static let observedWindow: TimeInterval = 5

  private weak var registrar: FlutterPluginRegistrar?
  private var channel: FlutterBasicMessageChannel?
  private var content: ReplayEmbeddedContent?
  private weak var host: UIView?
  private var attached: TimeInterval = 0

  init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = OpenTelemetrySessionReplayPlugin(registrar: registrar)
    let channel = FlutterBasicMessageChannel(name: channelName, binaryMessenger: registrar.messenger(),
                                             codec: FlutterBinaryCodec.sharedInstance())
    channel.setMessageHandler { [weak plugin] message, reply in
      MainActor.assumeIsolated { reply(plugin?.receive(message as? Data) ?? Data([0])) }
    }
    plugin.channel = channel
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
    content.update(capture.wireframes, screen: capture.screen, mainThreadMicros: capture.walkMicros + decodeMicros)
    let observed = content.wasWalked(within: Self.observedWindow) || start - attached < Self.observedWindow
    return Data([observed ? 1 : 0])
  }

  static func uptime() -> TimeInterval {
    Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
  }
}

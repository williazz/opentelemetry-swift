/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import CryptoKit
  import Foundation
  import UIKit

  /// The source of an animated image shown by an image view, read without linking the library that drew it.
  /// SDWebImage's `SDAnimatedImage` keeps its encoded bytes as `animatedImageData` and its frame timing per
  /// index; `SDAnimatedImageView` keeps the frame it shows and, through `UIView+WebCache`, the URL it loaded.
  enum ReplayAnimatedImage {
    struct Source {
      let data: NSData?
      let url: String?
      let loopStartMs: Int64?
    }

    private static let dataKey = "animatedImageData"
    private static let frameCountKey = "animatedImageFrameCount"
    private static let durationSelector = NSSelectorFromString("animatedImageDurationAtIndex:")
    private static let frameIndexKey = "currentFrameIndex"
    private static let urlKey = "sd_imageURL"
    private static let credentialParameters: Set<String> = [
      "token", "access_token", "id_token", "auth", "authorization", "key", "apikey", "api_key", "sig", "signature",
      "secret", "password", "session", "sessionid", "credential", "credentials",
    ]

    /// Loop starts kept per image view, so the phase sent stays put while the animation runs on.
    @MainActor private static let loopStarts = NSMapTable<UIImageView, NSNumber>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    /// SHA-256 per source bytes, so each animation is hashed once on the capture queue.
    nonisolated(unsafe) private static let hashes = NSMapTable<NSData, NSString>(keyOptions: [.weakMemory, .objectPointerPersonality],
                                                              valueOptions: .strongMemory)
    private static let lock = NSLock()

    /// The source of `image` as `imageView` shows it, or `nil` when it is not an animation the SDK can read.
    @MainActor
    static func source(of imageView: UIImageView, image: UIImage, nowMs: Int64) -> Source? {
      guard image.responds(to: NSSelectorFromString(frameCountKey)),
            let frameCount = image.value(forKey: frameCountKey) as? Int, frameCount > 1 else { return nil }
      let data = image.responds(to: NSSelectorFromString(dataKey)) ? image.value(forKey: dataKey) as? NSData : nil
      let url = imageView.responds(to: NSSelectorFromString(urlKey)) ? (imageView.value(forKey: urlKey) as? URL).flatMap(sanitized) : nil
      guard data != nil || url != nil else { return nil }
      return Source(data: data, url: url, loopStartMs: loopStart(of: imageView, image: image, frameCount: frameCount, nowMs: nowMs))
    }

    /// The asset to send for `source`. Hashing runs here, on the capture queue, once per source.
    static func asset(for source: Source) -> ReplayAsset? {
      var asset = ReplayAsset(url: source.url, loopStartMs: source.loopStartMs)
      if let data = source.data, let mimeType = mimeType(of: data) {
        asset.sha256 = sha256(of: data)
        asset.mimeType = mimeType
      }
      return asset.sha256 == nil && asset.url == nil ? nil : asset
    }

    /// `url` when it is http(s) with no user info and no query parameter that looks like a credential.
    static func sanitized(_ url: URL) -> String? {
      guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
            components.user == nil, components.password == nil, components.host?.isEmpty == false else { return nil }
      for item in components.queryItems ?? [] {
        let name = item.name.lowercased()
        if credentialParameters.contains(name) || name.hasPrefix("x-amz-") || name.hasPrefix("x-goog-") { return nil }
      }
      return url.absoluteString
    }

    @MainActor
    private static func loopStart(of imageView: UIImageView, image: UIImage, frameCount: Int, nowMs: Int64) -> Int64? {
      guard imageView.isAnimating, imageView.responds(to: NSSelectorFromString(frameIndexKey)),
            let index = imageView.value(forKey: frameIndexKey) as? Int, index < frameCount,
            image.responds(to: durationSelector) else { return nil }
      typealias DurationAt = @convention(c) (AnyObject, Selector, UInt) -> Double
      let durationAt = unsafeBitCast(image.method(for: durationSelector), to: DurationAt.self)
      var elapsed = 0.0
      var total = 0.0
      var longest = 0.0
      for frame in 0 ..< frameCount {
        let duration = durationAt(image, durationSelector, UInt(frame))
        if frame < index { elapsed += duration }
        total += duration
        longest = max(longest, duration)
      }
      guard total > 0 else { return nil }
      let candidate = nowMs - Int64((elapsed * 1000).rounded())
      if let kept = loopStarts.object(forKey: imageView)?.int64Value {
        let period = Int64((total * 1000).rounded())
        let drift = ((candidate - kept) % period + period) % period
        if min(drift, period - drift) <= Int64((longest * 2000).rounded()) { return kept }
      }
      loopStarts.setObject(NSNumber(value: candidate), forKey: imageView)
      return candidate
    }

    private static func sha256(of data: NSData) -> String {
      if let cached = lock.withLock({ hashes.object(forKey: data) }) { return cached as String }
      let digest = SHA256.hash(data: Data(referencing: data)).map { String(format: "%02x", $0) }.joined()
      lock.withLock { hashes.setObject(digest as NSString, forKey: data) }
      return digest
    }

    private static func mimeType(of data: NSData) -> String? {
      guard data.length >= 12 else { return nil }
      var header = [UInt8](repeating: 0, count: 12)
      data.getBytes(&header, length: 12)
      if header.starts(with: Array("GIF8".utf8)) { return "image/gif" }
      if header.starts(with: Array("RIFF".utf8)), Array(header[8 ..< 12]) == Array("WEBP".utf8) { return "image/webp" }
      if header.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/apng" }
      return nil
    }
  }
#endif

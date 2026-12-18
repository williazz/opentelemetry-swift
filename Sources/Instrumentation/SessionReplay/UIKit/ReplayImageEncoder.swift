/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import UIKit

  /// Downscales images and names each by a hash of its encoded bytes, so one image travels once per
  /// session however many wireframes show it. Runs on the capture queue.
  enum ReplayImageEncoder {
    private nonisolated(unsafe) static let cache = NSMapTable<UIImage, Box>.weakToStrongObjects()
    private static let lock = NSLock()

    final class Box {
      let resource: ReplayResource?
      init(_ resource: ReplayResource?) { self.resource = resource }
    }

    static func resources(for images: [Int: UIImage], in wireframes: inout [CapturedWireframe],
                          maximumDimension: Int) -> [ReplayResource] {
      var resources: [String: ReplayResource] = [:]
      for (index, image) in images where index < wireframes.count {
        guard let resource = resource(for: image, maximumDimension: maximumDimension) else { continue }
        wireframes[index].wireframe.imageId = resource.id
        resources[resource.id] = resource
      }
      return Array(resources.values)
    }

    static func resource(for image: UIImage, maximumDimension: Int) -> ReplayResource? {
      if let cached = lock.withLock({ cache.object(forKey: image) }) { return cached.resource }
      let resource = encode(image, maximumDimension: maximumDimension)
      lock.withLock { cache.setObject(Box(resource), forKey: image) }
      return resource
    }

    private static func encode(_ image: UIImage, maximumDimension: Int) -> ReplayResource? {
      let size = image.size
      guard size.width > 0, size.height > 0 else { return nil }
      let scale = min(1, CGFloat(maximumDimension) / max(size.width, size.height))
      let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      let renderer = UIGraphicsImageRenderer(size: target, format: format)
      let hasAlpha = image.isSymbolImage || {
        guard let alpha = image.cgImage?.alphaInfo else { return true }
        return ![.none, .noneSkipFirst, .noneSkipLast].contains(alpha)
      }()
      let data: Data
      let mimeType: String
      if hasAlpha {
        data = renderer.pngData { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        mimeType = "image/png"
      } else {
        data = renderer.jpegData(withCompressionQuality: 0.6) { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        mimeType = "image/jpeg"
      }
      let id = String(ReplaySampler.fnv1a64(data), radix: 16)
      return ReplayResource(id: id, mimeType: mimeType, width: Int(target.width), height: Int(target.height), data: data)
    }
  }
#endif

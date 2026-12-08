/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import SessionReplay

/// One walk of the Flutter render tree, as the Dart side's `ReplayCodec` encodes it.
struct FlutterReplayCapture {
  var walkMicros: Int
  var screen: String?
  var wireframes: [CapturedWireframe]
  /// Image identifiers of image wireframes, by index into `wireframes`.
  var imageRefs: [Int: UInt32] = [:]
}

/// Decodes `ReplayCodec` messages; see `lib/src/codec.dart` for the layout.
enum FlutterReplayDecoder {
  enum Failure: Error, Equatable {
    case truncated
    case version(UInt8)
    case value(String)
  }

  static let version: UInt8 = 1
  /// The fewest bytes one wireframe takes, which bounds the count a message may claim.
  static let minimumWireframeBytes = 32

  static func decode(_ data: Data) throws -> FlutterReplayCapture {
    var reader = Reader([UInt8](data))
    let version = try reader.uint8()
    guard version == Self.version else { throw Failure.version(version) }
    let walkMicros = Int(try reader.uint32())
    let screen = try reader.string()
    let count = Int(try reader.uint32())
    guard count <= reader.remaining / minimumWireframeBytes else { throw Failure.truncated }
    var wireframes: [CapturedWireframe] = []
    var imageRefs: [Int: UInt32] = [:]
    wireframes.reserveCapacity(count)
    for index in 0 ..< count {
      let (wireframe, imageRef) = try wireframe(&reader)
      wireframes.append(wireframe)
      if let imageRef { imageRefs[index] = imageRef }
    }
    return FlutterReplayCapture(walkMicros: walkMicros, screen: screen, wireframes: wireframes, imageRefs: imageRefs)
  }

  private static func wireframe(_ reader: inout Reader) throws -> (CapturedWireframe, UInt32?) {
    let key = Int64(try reader.uint32())
    let kinds: [Wireframe.Kind] = [.shape, .text, .image, .placeholder]
    let kindIndex = Int(try reader.uint8())
    guard kindIndex < kinds.count else { throw Failure.value("kind \(kindIndex)") }
    let flags = try reader.uint8()
    let roles: [CapturedWireframe.TextRole] = [.none, .display, .input, .secure]
    let roleIndex = Int(try reader.uint8())
    guard roleIndex < roles.count else { throw Failure.value("role \(roleIndex)") }
    let overrides: [ReplayPrivacyOverride?] = [nil, .mask, .unmask, .hide]
    let overrideIndex = Int(try reader.uint8())
    guard overrideIndex < overrides.count else { throw Failure.value("privacy \(overrideIndex)") }
    let frame = try reader.rect()
    let clip = flags & 1 != 0 ? try reader.rect() : nil
    let background = flags & 2 != 0 ? color(try reader.uint32()) : nil
    var borderColor: ReplayColor?
    var borderWidth = 0.0
    if flags & 4 != 0 {
      borderColor = color(try reader.uint32())
      borderWidth = try reader.float()
    }
    let cornerRadius = try reader.float()
    let opacity = try reader.float()
    var text: ReplayText?
    if flags & 8 != 0 {
      let value = try reader.string()
      let fontSize = try reader.float()
      let textColor = try reader.uint8() != 0 ? color(try reader.uint32()) : nil
      let isBold = try reader.uint8() != 0
      let alignments: [ReplayText.Alignment] = [.left, .center, .right]
      let alignment = Int(try reader.uint8())
      let isTopAligned = try reader.uint8() != 0
      let maximumLines = Int(try reader.uint16())
      let families: [ReplayText.Family?] = [nil, .serif, .mono, .rounded]
      let family = Int(try reader.uint8())
      guard alignment < alignments.count, family < families.count else { throw Failure.value("text") }
      text = ReplayText(value: value ?? "", color: textColor, fontSize: fontSize, isBold: isBold,
                        alignment: alignments[alignment], isTopAligned: isTopAligned, maximumLines: maximumLines,
                        family: families[family])
    }
    let label = flags & 16 != 0 ? try reader.string() : nil
    let imageRef = flags & 32 != 0 ? try reader.uint32() : nil
    let wireframe = Wireframe(id: key, kind: kinds[kindIndex], frame: frame, clip: clip, background: background,
                              borderColor: borderColor, borderWidth: borderWidth, cornerRadius: cornerRadius,
                              opacity: min(1, max(0, opacity)), text: text, label: label)
    return (CapturedWireframe(wireframe, textRole: roles[roleIndex], privacyOverride: overrides[overrideIndex]), imageRef)
  }

  /// Decodes an image message: u32 identifier, u16 width, u16 height, then unpremultiplied RGBA.
  static func image(_ data: Data) throws -> (id: UInt32, width: Int, height: Int, rgba: Data) {
    var reader = Reader([UInt8](data.prefix(8)))
    let id = try reader.uint32()
    let width = Int(try reader.uint16())
    let height = Int(try reader.uint16())
    guard width > 0, height > 0, data.count == 8 + width * height * 4 else { throw Failure.truncated }
    return (id, width, height, data.dropFirst(8))
  }

  private static func color(_ rgba: UInt32) -> ReplayColor {
    ReplayColor(red: UInt8(rgba >> 24), green: UInt8((rgba >> 16) & 0xFF), blue: UInt8((rgba >> 8) & 0xFF),
                alpha: UInt8(rgba & 0xFF))
  }

  struct Reader {
    private let bytes: [UInt8]
    private var offset = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var remaining: Int { bytes.count - offset }

    mutating func uint8() throws -> UInt8 {
      guard remaining >= 1 else { throw Failure.truncated }
      defer { offset += 1 }
      return bytes[offset]
    }

    mutating func uint16() throws -> UInt16 {
      UInt16(try uint8()) | UInt16(try uint8()) << 8
    }

    mutating func uint32() throws -> UInt32 {
      guard remaining >= 4 else { throw Failure.truncated }
      defer { offset += 4 }
      return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16
        | UInt32(bytes[offset + 3]) << 24
    }

    mutating func float() throws -> Double {
      let value = Double(Float(bitPattern: try uint32()))
      guard value.isFinite else { throw Failure.value("float") }
      return value
    }

    mutating func rect() throws -> ReplayRect {
      ReplayRect(x: try float(), y: try float(), width: try float(), height: try float())
    }

    mutating func string() throws -> String? {
      let length = try uint32()
      if length == 0xFFFF_FFFF { return nil }
      guard Int(length) <= remaining else { throw Failure.truncated }
      defer { offset += Int(length) }
      return String(decoding: bytes[offset ..< offset + Int(length)], as: UTF8.self)
    }
  }
}

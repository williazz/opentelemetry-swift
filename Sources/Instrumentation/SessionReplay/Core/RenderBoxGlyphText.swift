/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Text recovered from a RenderBox display list's debug description, where SwiftUI's rasterized
/// text appears as glyph names: each `(draw (CTM [size …]) (font "name(…)") (glyphs "\A \space …"))`
/// is one line.
struct RenderBoxGlyphText: Equatable {
  var text: String
  var fontSize: Double
  var isBold: Bool

  init(text: String, fontSize: Double, isBold: Bool) {
    self.text = text
    self.fontSize = fontSize
    self.isBold = isBold
  }

  init?(debugDescription description: String) {
    var lines: [String] = []
    var fontSize = 17.0
    var isBold = false
    var searchStart = description.startIndex
    while let glyphs = description.range(of: "(glyphs \"", range: searchStart ..< description.endIndex),
          let close = description.range(of: "\")", range: glyphs.upperBound ..< description.endIndex) {
      let names = description[glyphs.upperBound ..< close.lowerBound].split(separator: " ")
      lines.append(String(names.map { Self.character(forGlyph: $0.hasPrefix("\\") ? $0.dropFirst() : $0) }))
      let before = description[searchStart ..< glyphs.lowerBound]
      if let ctm = before.range(of: "(CTM [", options: .backwards),
         let size = Double(before[ctm.upperBound...].prefix { $0 != " " }), size > 0 {
        fontSize = size
      }
      if let font = before.range(of: "(font \"name(", options: .backwards) {
        isBold = isBold || before[font.upperBound...].prefix { $0 != ")" }.contains("Bold")
      }
      searchStart = close.upperBound
    }
    let text = lines.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty else { return nil }
    self.text = text
    self.fontSize = fontSize
    self.isBold = isBold
  }

  private static let named: [Substring: Character] = [
    "space": " ", "period": ".", "comma": ",", "colon": ":", "semicolon": ";", "hyphen": "-", "endash": "–",
    "emdash": "—", "exclam": "!", "question": "?", "quotesingle": "'", "quoteright": "’", "quoteleft": "‘",
    "quotedbl": "\"", "quotedblleft": "“", "quotedblright": "”", "parenleft": "(", "parenright": ")",
    "bracketleft": "[", "bracketright": "]", "slash": "/", "backslash": "\\", "ampersand": "&", "at": "@",
    "numbersign": "#", "percent": "%", "plus": "+", "equal": "=", "less": "<", "greater": ">", "underscore": "_",
    "asterisk": "*", "dollar": "$", "ellipsis": "…", "bullet": "•",
    "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7",
    "eight": "8", "nine": "9",
  ]

  /// A glyph name by the Adobe Glyph List conventions: a letter, a named symbol, or `uniXXXX`.
  static func character(forGlyph raw: Substring) -> Character {
    let name = raw.split(separator: ".", maxSplits: 1).first ?? raw
    if name.count == 1, let only = name.first { return only }
    if let character = named[name] { return character }
    if name.hasPrefix("uni"), name.count == 7, let code = UInt32(name.dropFirst(3), radix: 16),
       let scalar = Unicode.Scalar(code) {
      return Character(scalar)
    }
    return "?"
  }
}

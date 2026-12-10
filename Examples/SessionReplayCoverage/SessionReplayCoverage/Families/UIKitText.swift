/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

@MainActor
enum UIKitTextFamily: CoverageFamily {
  nonisolated static let name = "UIKitText"

  static var screens: [CoverageScreen] {
    [label, labelLayout, font, attributed, attributedRich, textField, textView, searchField, inputViews, cursor, pickers]
  }

  static let pangram = "The quick brown fox jumps over the lazy dog"
  static let paragraph = "Session replay rebuilds each frame from the view tree. Long text wraps across several lines, "
    + "and the last visible line ends with an ellipsis when the label runs out of room to draw it all."

  private static func text(_ text: String, _ configure: (UILabel) -> Void = { _ in }) -> UILabel {
    let label = UILabel()
    label.text = text
    configure(label)
    return label
  }

  static var label: CoverageScreen {
    CoverageScreen(id: "uikit.text.label", components: ["UILabel"]) {
      SampleGridViewController("UILabel", [
        KitA.tile("UILabel#default", "default body", height: 44) { text("Hello, world") },
        KitA.tile("UILabel#title", "title1 bold", height: 44) {
          text("Title") { $0.font = .systemFont(ofSize: 28, weight: .bold) }
        },
        KitA.tile("UILabel#color", "textColor blue", height: 44) { text("Blue text") { $0.textColor = .systemBlue } },
        KitA.tile("UILabel#center", "centered, background", height: 44) {
          text("Centered") { $0.textAlignment = .center; $0.backgroundColor = .systemYellow }
        },
        KitA.tile("UILabel#right", "right aligned", height: 44) { text("Right") { $0.textAlignment = .right } },
        KitA.tile("UILabel#rounded", "rounded badge", height: 44) {
          text("NEW") {
            $0.textAlignment = .center; $0.backgroundColor = .systemRed; $0.textColor = .white
            $0.font = .systemFont(ofSize: 13, weight: .heavy); $0.layer.cornerRadius = 22; $0.clipsToBounds = true
          }
        },
        KitA.tile("UILabel#disabled", "isEnabled false", height: 44) { text("Disabled label") { $0.isEnabled = false } },
        KitA.tile("UILabel#highlighted", "isHighlighted", height: 44) {
          text("Highlighted") { $0.highlightedTextColor = .systemPink; $0.isHighlighted = true }
        },
        KitA.tile("UILabel#shadow", "shadowColor", height: 44) {
          text("Shadowed") {
            $0.font = .systemFont(ofSize: 24, weight: .bold); $0.shadowColor = .systemGray2; $0.shadowOffset = CGSize(width: 2, height: 2)
          }
        },
        KitA.tile("UILabel#dark", "white on black", height: 44) {
          text("  Dark background") { $0.textColor = .white; $0.backgroundColor = .black }
        },
        KitA.tile("UILabel#secondary", "secondaryLabel, footnote", height: 44) {
          text("Secondary footnote") { $0.textColor = .secondaryLabel; $0.font = .preferredFont(forTextStyle: .footnote) }
        },
        KitA.tile("UILabel#alpha", "alpha 0.4", height: 44) { text("Faded label") { $0.alpha = 0.4 } },
      ])
    }
  }

  static var labelLayout: CoverageScreen {
    CoverageScreen(id: "uikit.text.label-layout", components: ["UILabel", "UILabel.numberOfLines", "UILabel.lineBreakMode", "UILabel.adjustsFontSizeToFitWidth"]) {
      SampleGridViewController("UILabel numberOfLines, lineBreakMode, scripts", [
        KitA.tile("UILabel.numberOfLines#0", "numberOfLines 0", height: 84, full: true) { text(paragraph) { $0.numberOfLines = 0 } },
        KitA.tile("UILabel.numberOfLines#2", "numberOfLines 2, tail", height: 44, full: true) {
          text(paragraph) { $0.numberOfLines = 2; $0.lineBreakMode = .byTruncatingTail }
        },
        KitA.tile("UILabel.lineBreakMode#truncate-tail", "byTruncatingTail", height: 24) { text(pangram) },
        KitA.tile("UILabel.lineBreakMode#truncate-middle", "byTruncatingMiddle", height: 24) { text(pangram) { $0.lineBreakMode = .byTruncatingMiddle } },
        KitA.tile("UILabel.lineBreakMode#truncate-head", "byTruncatingHead", height: 24) { text(pangram) { $0.lineBreakMode = .byTruncatingHead } },
        KitA.tile("UILabel.lineBreakMode#clip", "byClipping", height: 24) { text(pangram) { $0.lineBreakMode = .byClipping } },
        KitA.tile("UILabel.adjustsFontSizeToFitWidth#shrink", "adjustsFontSizeToFitWidth", height: 30) {
          text(pangram) { $0.adjustsFontSizeToFitWidth = true; $0.minimumScaleFactor = 0.3; $0.font = .systemFont(ofSize: 22) }
        },
        KitA.tile("UILabel.lineBreakMode#char-wrap", "byCharWrapping, 2 lines", height: 44) {
          text("Supercalifragilisticexpialidocious-and-more") { $0.numberOfLines = 2; $0.lineBreakMode = .byCharWrapping }
        },
        KitA.tile("UILabel#rtl", "Hebrew, natural alignment", height: 30) { text("שלום עולם, מה שלומך") { $0.textAlignment = .natural } },
        KitA.tile("UILabel#arabic", "Arabic", height: 30) { text("مرحبا بالعالم") { $0.font = .systemFont(ofSize: 20) } },
        KitA.tile("UILabel#cjk", "CJK", height: 30) { text("你好世界 こんにちは 안녕") },
        KitA.tile("UILabel#emoji", "emoji", height: 30) { text("👋🏽 🚀 ✅ 🇺🇸 👨‍👩‍👧") { $0.font = .systemFont(ofSize: 22) } },
        KitA.tile("UILabel#dynamic-type", "preferredFont largeTitle", height: 44) {
          text("Large title") { $0.font = .preferredFont(forTextStyle: .largeTitle); $0.adjustsFontForContentSizeCategory = true }
        },
        KitA.tile("UILabel#vertical-center", "tall frame, centred text", height: 44) {
          text("Centred vertically") { $0.backgroundColor = .systemGray6 }
        },
      ])
    }
  }

  static var font: CoverageScreen {
    func sample(_ variant: String, _ caption: String, _ font: UIFont) -> Sample {
      KitA.tile("UIFont#\(variant)", caption, height: 34) { text("Quick brown fox 0123") { $0.font = font; $0.adjustsFontSizeToFitWidth = true } }
    }
    func styled(_ style: UIFont.TextStyle) -> UIFont { .preferredFont(forTextStyle: style) }
    func design(_ design: UIFontDescriptor.SystemDesign, size: CGFloat = 20) -> UIFont {
      let base = UIFont.systemFont(ofSize: size)
      return UIFont(descriptor: base.fontDescriptor.withDesign(design) ?? base.fontDescriptor, size: size)
    }
    return CoverageScreen(id: "uikit.text.font", components: ["UIFont", "UIFontDescriptor.SystemDesign"]) {
      SampleGridViewController("UIFont", [
        sample("largeTitle", "largeTitle", styled(.largeTitle)),
        sample("title1", "title1", styled(.title1)),
        sample("headline", "headline", styled(.headline)),
        sample("body", "body", styled(.body)),
        sample("footnote", "footnote", styled(.footnote)),
        sample("caption2", "caption2", styled(.caption2)),
        sample("ultralight", "weight ultraLight 22", .systemFont(ofSize: 22, weight: .ultraLight)),
        sample("black", "weight black 22", .systemFont(ofSize: 22, weight: .black)),
        sample("italic", "italicSystemFont", .italicSystemFont(ofSize: 20)),
        sample("monospaced", "monospacedSystemFont", .monospacedSystemFont(ofSize: 18, weight: .regular)),
        KitA.tile("UIFontDescriptor.SystemDesign#monospaced", "design monospaced", height: 34) { text("Quick brown fox 0123") { $0.font = design(.monospaced) } },
        sample("monospaced-digit", "monospacedDigitSystemFont", .monospacedDigitSystemFont(ofSize: 20, weight: .medium)),
        KitA.tile("UIFontDescriptor.SystemDesign#rounded", "design rounded", height: 34) { text("Quick brown fox 0123") { $0.font = design(.rounded) } },
        KitA.tile("UIFontDescriptor.SystemDesign#serif", "design serif", height: 34) { text("Quick brown fox 0123") { $0.font = design(.serif) } },
        sample("condensed", "width condensed", .systemFont(ofSize: 20, weight: .bold, width: .condensed)),
        sample("expanded", "width expanded", .systemFont(ofSize: 18, weight: .regular, width: .expanded)),
        sample("georgia", "Georgia", UIFont(name: "Georgia", size: 20) ?? .systemFont(ofSize: 20)),
        sample("menlo", "Menlo bold", UIFont(name: "Menlo-Bold", size: 17) ?? .systemFont(ofSize: 17)),
        sample("snell", "Snell Roundhand", UIFont(name: "SnellRoundhand", size: 22) ?? .systemFont(ofSize: 22)),
      ])
    }
  }
}

/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

@MainActor
extension UIKitTextFamily {
  private static func attributedLabel(_ string: NSAttributedString, lines: Int = 0) -> UILabel {
    let label = UILabel()
    label.attributedText = string
    label.numberOfLines = lines
    return label
  }

  private static func runs(_ parts: [(String, [NSAttributedString.Key: Any])]) -> NSAttributedString {
    let out = NSMutableAttributedString()
    for (text, attributes) in parts { out.append(NSAttributedString(string: text, attributes: attributes)) }
    return out
  }

  static var attributed: CoverageScreen {
    let body = UIFont.systemFont(ofSize: 17)
    return CoverageScreen(id: "uikit.text.attributed", components: ["NSAttributedString", "NSTextAttachment", "NSParagraphStyle"]) {
      SampleGridViewController("NSAttributedString in UILabel", [
        KitA.tile("NSAttributedString#fonts-colors", "mixed fonts and colours", height: 44, full: true) {
          attributedLabel(runs([
            ("Bold ", [.font: UIFont.boldSystemFont(ofSize: 20)]),
            ("red ", [.font: body, .foregroundColor: UIColor.systemRed]),
            ("serif ", [.font: UIFont(name: "Georgia-Italic", size: 20) ?? body]),
            ("mono", [.font: UIFont.monospacedSystemFont(ofSize: 17, weight: .semibold), .foregroundColor: UIColor.systemTeal]),
          ]))
        },
        KitA.tile("NSAttributedString#underline", "underline styles", height: 44) {
          attributedLabel(runs([
            ("single ", [.underlineStyle: NSUnderlineStyle.single.rawValue]),
            ("double", [.underlineStyle: NSUnderlineStyle.double.rawValue, .underlineColor: UIColor.systemOrange]),
          ]))
        },
        KitA.tile("NSAttributedString#strikethrough", "strikethrough", height: 44) {
          attributedLabel(runs([("$49.99", [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: UIColor.secondaryLabel]),
                                ("  $19.99", [.font: UIFont.boldSystemFont(ofSize: 17)])]))
        },
        KitA.tile("NSAttributedString#background", "backgroundColor highlight", height: 44) {
          attributedLabel(runs([("Find the ", [:]), ("highlighted", [.backgroundColor: UIColor.systemYellow]), (" word", [:])]))
        },
        KitA.tile("NSAttributedString#baseline", "baselineOffset, kern", height: 44) {
          attributedLabel(runs([("E = mc", [.font: body]),
                                ("2", [.font: UIFont.systemFont(ofSize: 11), .baselineOffset: 8]),
                                ("  S P A C E D", [.kern: 4, .font: UIFont.systemFont(ofSize: 13)])]))
        },
        KitA.tile("NSAttributedString#stroke", "strokeWidth outline", height: 44) {
          attributedLabel(runs([("Outline ", [.strokeWidth: 3, .strokeColor: UIColor.systemBlue, .font: UIFont.boldSystemFont(ofSize: 24)]),
                                ("Fill", [.strokeWidth: -3, .strokeColor: UIColor.black, .foregroundColor: UIColor.systemYellow,
                                          .font: UIFont.boldSystemFont(ofSize: 24)])]))
        },
        KitA.tile("NSAttributedString#shadow", "NSShadow", height: 44) {
          let shadow = NSShadow()
          shadow.shadowColor = UIColor.systemPurple.withAlphaComponent(0.6)
          shadow.shadowOffset = CGSize(width: 2, height: 3)
          shadow.shadowBlurRadius = 3
          return attributedLabel(runs([("Shadow text", [.shadow: shadow, .font: UIFont.boldSystemFont(ofSize: 22)])]))
        },
        KitA.tile("NSAttributedString#obliqueness", "obliqueness, expansion", height: 44) {
          attributedLabel(runs([("Slanted ", [.obliqueness: 0.3]), ("wide", [.expansion: 0.5])]))
        },
        KitA.tile("NSTextAttachment#symbol", "NSTextAttachment SF Symbol", height: 44) {
          let string = NSMutableAttributedString(string: "Rated ")
          for _ in 0..<3 {
            string.append(NSAttributedString(attachment: NSTextAttachment(image: KitA.symbol("star.fill").withTintColor(.systemOrange, renderingMode: .alwaysOriginal))))
          }
          string.append(NSAttributedString(string: " 3/5"))
          return attributedLabel(string)
        },
        KitA.tile("NSTextAttachment#image", "attachment photo", height: 44) {
          let attachment = NSTextAttachment()
          attachment.image = KitA.photo
          attachment.bounds = CGRect(x: 0, y: -8, width: 40, height: 28)
          let string = NSMutableAttributedString(string: "Photo ")
          string.append(NSAttributedString(attachment: attachment))
          string.append(NSAttributedString(string: " inline"))
          return attributedLabel(string)
        },
        KitA.tile("NSParagraphStyle#indent-spacing", "paragraph style: indent, spacing, centre", height: 120, full: true) {
          let indent = NSMutableParagraphStyle()
          indent.firstLineHeadIndent = 24
          indent.headIndent = 8
          indent.lineSpacing = 6
          indent.paragraphSpacing = 8
          let centered = NSMutableParagraphStyle()
          centered.alignment = .center
          return attributedLabel(runs([
            ("First paragraph has a first line indent, line spacing of six points and a hanging head indent for the rest.\n",
             [.paragraphStyle: indent, .font: UIFont.systemFont(ofSize: 15)]),
            ("Centred second paragraph", [.paragraphStyle: centered, .font: UIFont.italicSystemFont(ofSize: 15), .foregroundColor: UIColor.systemIndigo]),
          ]))
        },
        KitA.tile("NSAttributedString#link-label", "link attribute in UILabel", height: 44) {
          attributedLabel(runs([("Visit ", [:]), ("opentelemetry.io", [.link: URL(string: "https://opentelemetry.io")!])]))
        },
        KitA.tile("NSAttributedString#alpha", "foreground alpha 0.35", height: 44) {
          attributedLabel(runs([("Ghost ", [.foregroundColor: UIColor.label.withAlphaComponent(0.35)]), ("solid", [:])]))
        },
      ])
    }
  }

  static var attributedRich: CoverageScreen {
    CoverageScreen(id: "uikit.text.attributed-sources", components: ["NSAttributedString", "AttributedString", "NSTextList"]) {
      SampleGridViewController("AttributedString markdown, HTML, links", [
        KitA.tile("AttributedString#markdown", "AttributedString(markdown:)", height: 60, full: true) {
          let markdown = (try? AttributedString(markdown: "**Bold**, *italic*, `code`, ~~struck~~ and [a link](https://example.com)"))
            ?? AttributedString("markdown")
          return attributedLabel(NSAttributedString(markdown))
        },
        KitA.tile("NSAttributedString#html", "documentType html", height: 90, full: true) {
          let html = "<h3 style='font-family:-apple-system'>HTML heading</h3><p style='font-family:-apple-system'>A <b>bold</b> word, a "
            + "<span style='color:#E69F00'>coloured</span> span and a <a href='https://example.com'>link</a>.</p>"
          let string = (try? NSAttributedString(data: Data(html.utf8), options: [.documentType: NSAttributedString.DocumentType.html,
                                                                                    .characterEncoding: String.Encoding.utf8.rawValue],
                                                documentAttributes: nil)) ?? NSAttributedString(string: "html")
          return attributedLabel(string)
        },
        KitA.tile("NSAttributedString#textview-link", "link in UITextView", height: 50, full: true) {
          let view = UITextView()
          view.isEditable = false
          view.isScrollEnabled = false
          view.attributedText = runs([("Read the ", [.font: UIFont.systemFont(ofSize: 17)]),
                                      ("documentation", [.link: URL(string: "https://opentelemetry.io/docs")!, .font: UIFont.systemFont(ofSize: 17)]),
                                      (" for details.", [.font: UIFont.systemFont(ofSize: 17)])])
          view.linkTextAttributes = [.foregroundColor: UIColor.systemOrange, .underlineStyle: NSUnderlineStyle.single.rawValue]
          return view
        },
        KitA.tile("NSTextList#bullets", "NSTextList bullets", height: 90, full: true) {
          let style = NSMutableParagraphStyle()
          style.textLists = [NSTextList(markerFormat: .disc, options: 0)]
          style.headIndent = 20
          let string = NSMutableAttributedString()
          for item in ["Replay text", "Replay images", "Replay controls"] {
            string.append(NSAttributedString(string: "\t•\t\(item)\n", attributes: [.paragraphStyle: style, .font: UIFont.systemFont(ofSize: 16)]))
          }
          return attributedLabel(string)
        },
        KitA.tile("NSAttributedString#dark", "attributed on dark", height: 44, full: true) {
          let label = attributedLabel(runs([("  Dark ", [.foregroundColor: UIColor.white, .font: UIFont.boldSystemFont(ofSize: 20)]),
                                            ("mode ", [.foregroundColor: UIColor.systemYellow, .font: UIFont.systemFont(ofSize: 20)]),
                                            ("text", [.foregroundColor: UIColor.systemCyan, .underlineStyle: NSUnderlineStyle.single.rawValue])]))
          label.backgroundColor = .black
          return label
        },
      ])
    }
  }
}

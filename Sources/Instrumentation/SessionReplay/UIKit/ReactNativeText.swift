/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  import UIKit

  /// Reads the text React Native draws itself, without linking React Native.
  ///
  /// The New Architecture (Fabric) draws `<Text>` in `RCTParagraphComponentView`, which publishes
  /// the paragraph as `attributedText` "to be only used by external introspection and debug
  /// tools". The legacy architecture draws it in `RCTTextView`, from its `_textStorage` at
  /// `_contentFrame`.
  @MainActor
  final class ReactNativeText {
    struct Paragraph {
      let text: NSAttributedString
      /// Where the text is drawn, in the view's bounds.
      let contentFrame: CGRect
    }

    private let fabricParagraph: AnyClass?
    private let legacyTextView: AnyClass?
    private let legacyTextStorage: Ivar?
    private let legacyContentFrame: Ivar?
    private static let attributedTextKey = "attributedText"

    init() {
      fabricParagraph = NSClassFromString("RCTParagraphComponentView")
      let legacy = NSClassFromString("RCTTextView")
      legacyTextStorage = legacy.flatMap { Self.ivar(named: "_textStorage", in: $0, encodedAs: "@") }
      legacyContentFrame = legacy.flatMap { Self.ivar(named: "_contentFrame", in: $0, encodedAs: "{CGRect=") }
      legacyTextView = legacyTextStorage == nil ? nil : legacy
    }

    func paragraph(of view: UIView) -> Paragraph? {
      if let fabricParagraph, view.isKind(of: fabricParagraph) {
        guard view.responds(to: NSSelectorFromString(Self.attributedTextKey)),
              let text = view.value(forKey: Self.attributedTextKey) as? NSAttributedString else { return nil }
        return Paragraph(text: text, contentFrame: view.bounds)
      }
      if let legacyTextView, let legacyTextStorage, view.isKind(of: legacyTextView) {
        guard let text = object_getIvar(view, legacyTextStorage) as? NSAttributedString else { return nil }
        let frame = legacyContentFrame.map { Self.rect(at: $0, in: view) } ?? view.bounds
        return Paragraph(text: text, contentFrame: frame.isEmpty ? view.bounds : frame)
      }
      return nil
    }

    struct Line {
      let text: NSAttributedString
      /// The line's used rectangle in the paragraph's content frame.
      let frame: CGRect
    }

    /// The paragraph's lines as React Native lays them out: TextKit with no line fragment padding
    /// and no font leading, in a container the size of the content frame. Kept on the view until
    /// its text or size changes.
    func lines(of paragraph: Paragraph, in view: UIView) -> [Line] {
      let size = paragraph.contentFrame.size
      if let cached = objc_getAssociatedObject(view, &Self.linesKey) as? LineLayout,
         cached.size == size, cached.text.isEqual(to: paragraph.text) {
        return cached.lines
      }
      let storage = NSTextStorage(attributedString: paragraph.text)
      let container = NSTextContainer(size: CGSize(width: size.width, height: size.height + 1))
      container.lineFragmentPadding = 0
      let layout = NSLayoutManager()
      layout.usesFontLeading = false
      layout.addTextContainer(container)
      storage.addLayoutManager(layout)
      var lines: [Line] = []
      layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, used, _, glyphs, _ in
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let text = paragraph.text.attributedSubstring(from: characters)
        let kept = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kept.isEmpty, let start = text.string.range(of: kept) else { return }
        lines.append(Line(text: text.attributedSubstring(from: NSRange(start, in: text.string)), frame: used))
      }
      objc_setAssociatedObject(view, &Self.linesKey, LineLayout(text: paragraph.text, size: size, lines: lines),
                               .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      return lines
    }

    private final class LineLayout {
      let text: NSAttributedString
      let size: CGSize
      let lines: [Line]
      init(text: NSAttributedString, size: CGSize, lines: [Line]) {
        self.text = text
        self.size = size
        self.lines = lines
      }
    }

    private nonisolated(unsafe) static var linesKey: UInt8 = 0

    private static func ivar(named name: String, in owner: AnyClass, encodedAs prefix: String) -> Ivar? {
      guard let ivar = class_getInstanceVariable(owner, name),
            let encoding = ivar_getTypeEncoding(ivar), String(cString: encoding).hasPrefix(prefix) else { return nil }
      return ivar
    }

    private static func rect(at ivar: Ivar, in object: AnyObject) -> CGRect {
      Unmanaged.passUnretained(object).toOpaque().advanced(by: ivar_getOffset(ivar)).load(as: CGRect.self)
    }
  }
#endif

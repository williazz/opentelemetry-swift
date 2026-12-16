/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import SessionReplay
import XCTest

final class RenderBoxGlyphTextTests: XCTestCase {
  func testReadsBoldTitleFromGlyphNamesAndTransform() throws {
    let description = #"""
    (display-list
      (layer
        (contents
          (draw (CTM [28 0; 0 -28; 0 26.6667]) (font "name(.SFUI-Bold)")
            (glyphs "\A \space \s \h \e \e \t")
            (positions "0 0 0.705811 0 0.917236 0 1.44556 0 2.04346 0 2.61206 0 3.18066 0")
            (rendering-style "61") (color "rgb(1, 1, 1)")))))
    """#

    let text = try XCTUnwrap(RenderBoxGlyphText(debugDescription: description))

    XCTAssertEqual(text, RenderBoxGlyphText(text: "A sheet", fontSize: 28, isBold: true))
  }

  func testJoinsWrappedLinesAndMapsNamedGlyphs() throws {
    let description = #"""
    (draw (CTM [17 0; 0 -17; 0 16.3333]) (font "name(.SFUI-Regular_wdth_opsz110000_GRAD_wght)")
      (glyphs "\S \w \i \p \e \space \d \o \w \n \comma \space \t \w \o \hyphen \five \period"))
    (draw (CTM [17 0; 0 -17; 0 38.3333]) (font "name(.SFUI-Regular_wdth_opsz110000_GRAD_wght)")
      (glyphs "\c \l \o \s \e \uni00E9 \exclam"))
    """#

    let text = try XCTUnwrap(RenderBoxGlyphText(debugDescription: description))

    XCTAssertEqual(text.text, "Swipe down, two-5. closeé!")
    XCTAssertEqual(text.fontSize, 17)
    XCTAssertFalse(text.isBold)
  }

  func testDrawingWithOnlyPathsHasNoText() {
    let description = #"(display-list (layer (contents (draw (CTM [1 0; 0 1; 0 0]) (path "8.46 16.92 m 13.13 16.92 l h")))))"#

    XCTAssertNil(RenderBoxGlyphText(debugDescription: description))
  }

  func testUnknownGlyphNamesBecomeQuestionMarks() {
    XCTAssertEqual(RenderBoxGlyphText.character(forGlyph: "a.sc"), "a")
    XCTAssertEqual(RenderBoxGlyphText.character(forGlyph: "f_f_i"), "?")
  }
}

/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import SessionReplay
import XCTest

final class ReplayFrameBuilderTests: XCTestCase {
  private func build(_ captured: [CapturedWireframe], privacy: ReplayPrivacy = .default, maximum: Int = 100) -> [Wireframe] {
    ReplayFrameBuilder.frame(timestamp: Date(), viewport: phone, screen: nil, captured: captured, privacy: privacy,
                             maximumWireframes: maximum).wireframes
  }

  func testDefaultPrivacyMasksEveryTextKeepingItsLength() {
    let result = build([CapturedWireframe(label(1, "Hello"), textRole: .display),
                        CapturedWireframe(label(2, "typed", 10, 40), textRole: .input)])

    XCTAssertEqual(result.map(\.text?.value), [nil, nil])
    XCTAssertEqual(result.map(\.text?.maskedLength), [5, 5])
  }

  func testInputMaskingShowsStaticText() {
    let result = build([CapturedWireframe(label(1, "Hello"), textRole: .display),
                        CapturedWireframe(label(2, "typed", 10, 40), textRole: .input)],
                       privacy: ReplayPrivacy(text: .inputs))

    XCTAssertEqual(result.map(\.text?.value), ["Hello", nil])
  }

  func testSecureTextIsMaskedEvenWithMaskingOff() {
    let result = build([CapturedWireframe(label(1, "hunter2"), textRole: .secure),
                        CapturedWireframe(label(2, "typed", 10, 40), textRole: .input)],
                       privacy: ReplayPrivacy(text: .none))

    XCTAssertEqual(result.map(\.text?.value), [nil, "typed"])
  }

  func testSecureTextIsSentAtAFixedLengthWhateverItsLength() {
    let result = build([CapturedWireframe(label(1, "a"), textRole: .secure),
                        CapturedWireframe(label(2, "correct horse battery staple", 10, 40), textRole: .secure)],
                       privacy: ReplayPrivacy(text: .none))

    XCTAssertEqual(result.map(\.text?.value), [nil, nil])
    XCTAssertEqual(result.map(\.text?.maskedLength), [3, 3])
  }

  func testAMaskOverrideMasksTextAndImagesWhateverTheConfiguration() {
    var image = Wireframe(id: 3, kind: .image, frame: ReplayRect(x: 0, y: 100, width: 40, height: 40))
    image.imageId = "abc"
    let result = build([CapturedWireframe(label(1, "Balance $12"), textRole: .display, privacyOverride: .mask),
                        CapturedWireframe(label(2, "typed", 10, 40), textRole: .input, privacyOverride: .mask),
                        CapturedWireframe(image, privacyOverride: .mask)],
                       privacy: ReplayPrivacy(text: .none, images: .content))

    XCTAssertEqual(result.map(\.text?.value), [nil, nil, nil])
    XCTAssertEqual(result.map(\.text?.maskedLength), [11, 5, nil])
    XCTAssertNil(result[2].imageId)
  }

  func testAnUnmaskOverrideShowsTextButNeverSecureText() {
    let result = build([CapturedWireframe(label(1, "Welcome"), textRole: .display, privacyOverride: .unmask),
                        CapturedWireframe(label(2, "typed", 10, 40), textRole: .input, privacyOverride: .unmask),
                        CapturedWireframe(label(3, "hunter2", 10, 70), textRole: .secure, privacyOverride: .unmask)])

    XCTAssertEqual(result.map(\.text?.value), ["Welcome", "typed", nil])
  }

  func testPlaceholderImagesDropTheirResource() {
    var image = Wireframe(id: 1, kind: .image, frame: ReplayRect(x: 0, y: 0, width: 40, height: 40))
    image.imageId = "abc"

    XCTAssertNil(build([CapturedWireframe(image)]).first?.imageId)
    XCTAssertEqual(build([CapturedWireframe(image)], privacy: ReplayPrivacy(images: .content)).first?.imageId, "abc")
  }

  func testWireframesHiddenBehindAnOpaqueShapeAreDropped() {
    let result = build([CapturedWireframe(label(1, "under")),
                        CapturedWireframe(shape(2, 0, 0, 390, 400)),
                        CapturedWireframe(label(3, "over"))])

    XCTAssertEqual(result.map(\.id), [2, 3])
  }

  func testTranslucentAndRoundedShapesHideNothing() {
    var rounded = shape(2, 0, 0, 390, 400)
    rounded.cornerRadius = 8
    let translucent = shape(3, 0, 0, 390, 400, color: ReplayColor(red: 0, green: 0, blue: 0, alpha: 100))

    let result = build([CapturedWireframe(label(1, "under")), CapturedWireframe(rounded), CapturedWireframe(translucent)])

    XCTAssertEqual(result.map(\.id), [1, 2, 3])
  }

  func testOffscreenAndFullyClippedWireframesAreDropped() {
    var clipped = shape(2, 0, 100, 100, 100)
    clipped.clip = ReplayRect(x: 0, y: 0, width: 100, height: 50)

    let result = build([CapturedWireframe(shape(1, 0, 900, 100, 100)), CapturedWireframe(clipped)])

    XCTAssertEqual(result, [])
  }

  func testAClipThatHidesNothingIsOmitted() {
    var partly = shape(1, 0, 0, 100, 100)
    partly.clip = ReplayRect(x: 0, y: 0, width: 390, height: 50)
    var whole = shape(2, 200, 0, 100, 100)
    whole.clip = ReplayRect(x: 0, y: 0, width: 390, height: 844)

    let result = build([CapturedWireframe(partly), CapturedWireframe(whole)])

    XCTAssertEqual(result.map(\.clip), [ReplayRect(x: 0, y: 0, width: 390, height: 50), nil])
  }

  func testAWireframeCapturedTwiceIsKeptOnceAtItsTopmostPosition() {
    let result = build([CapturedWireframe(label(1, "a")), CapturedWireframe(label(2, "b", 10, 40)), CapturedWireframe(label(1, "a"))])

    XCTAssertEqual(result.map(\.id), [2, 1])
  }

  func testTheTopmostWireframesSurviveTheLimit() {
    let captured = (1 ... 10).map { CapturedWireframe(label(Int64($0), "row", 10, Double($0) * 30)) }

    XCTAssertEqual(build(captured, maximum: 3).map(\.id), [8, 9, 10])
  }
}

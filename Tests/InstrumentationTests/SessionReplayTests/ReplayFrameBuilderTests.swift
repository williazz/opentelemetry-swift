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

  func testAMaskedLabelKeepsItsFill() {
    var chip = label(1, "Front")
    chip.background = ReplayColor(red: 0, green: 128, blue: 128)

    let result = build([CapturedWireframe(chip, textRole: .display)])

    XCTAssertNil(result.first?.text?.value)
    XCTAssertEqual(result.first?.background, ReplayColor(red: 0, green: 128, blue: 128))
  }

  func testAPathKeepsItsDataOnlyWhereImagesAreCapturedAndNothingHidesIt() {
    func drawn(_ id: Int64) -> Wireframe {
      var wireframe = shape(id, 10, Double(id) * 50, 40, 40)
      wireframe.background = nil
      wireframe.path = ReplayPath(d: "M0 0L40 40", stroke: ReplayColor(red: 0, green: 0, blue: 0), lineWidth: 2)
      return wireframe
    }

    let captured = [CapturedWireframe(drawn(1)),
                    CapturedWireframe(drawn(2), privacyOverride: .mask),
                    CapturedWireframe(drawn(3), textRole: .input)]

    let content = build(captured, privacy: ReplayPrivacy(text: .all, images: .content))
    let placeholder = build(captured)

    XCTAssertEqual(content.map(\.path?.d), ["M0 0L40 40", nil, nil])
    XCTAssertEqual(placeholder.map(\.path?.d), [nil, nil, nil])
    XCTAssertEqual(placeholder.map(\.path?.stroke), Array(repeating: ReplayColor(red: 0, green: 0, blue: 0), count: 3))
  }

  func testAnAnimatedImageKeepsItsAssetOnlyWhereImageContentIsCaptured() {
    func rock(_ id: Int64) -> Wireframe {
      Wireframe(id: id, kind: .image, frame: ReplayRect(x: 10, y: Double(id) * 50, width: 40, height: 40), imageId: "a1",
                asset: ReplayAsset(sha256: "ab12", mimeType: "image/gif"))
    }
    let captured = [CapturedWireframe(rock(1)), CapturedWireframe(rock(2), privacyOverride: .mask)]

    let content = build(captured, privacy: ReplayPrivacy(text: .all, images: .content))
    let placeholder = build(captured)

    XCTAssertEqual(content.map(\.asset?.sha256), ["ab12", nil])
    XCTAssertEqual(placeholder.map(\.asset?.sha256), [nil, nil])
  }

  func testMaskedTextKeepsNoColorRuns() {
    var link = label(1, "Read our policy")
    link.text?.colorRuns = [ReplayText.ColorRun(start: 9, length: 6, color: ReplayColor(red: 51, green: 102, blue: 204))]

    let result = build([CapturedWireframe(link, textRole: .display)])

    XCTAssertNil(result.first?.text?.value)
    XCTAssertEqual(result.first?.text?.colorRuns, [])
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

  func testGroupsBecomeRangesOfTheWireframesThatSurviveCulling() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let slide = ReplayAnimation(keyPath: .position, begin: now, duration: 0.35, from: [0, 0], to: [-390, 0])
    let finished = ReplayAnimation(keyPath: .opacity, begin: now.addingTimeInterval(-1), duration: 0.2, from: [0], to: [1])
    let groups = [CapturedGroup(animations: [slide, finished]),
                  CapturedGroup(scroll: ReplayScroll(containerId: 9, x: 0, y: 120))]
    let captured = [
      CapturedWireframe(shape(1, 0, 0, 390, 844)),
      CapturedWireframe(shape(2, 0, 2000, 10, 10), groups: [0]),
      CapturedWireframe(label(3, "Row"), groups: [0, 1]),
      CapturedWireframe(label(4, "Row", 10, 40), groups: [0, 1]),
      CapturedWireframe(shape(5, 0, 800, 390, 44), groups: [0]),
    ]

    let built = ReplayFrameBuilder.frame(timestamp: now, viewport: phone, screen: nil, captured: captured, groups: groups,
                                         privacy: .default, maximumWireframes: 100)

    XCTAssertEqual(built.wireframes.map(\.id), [1, 3, 4, 5])
    XCTAssertEqual(built.animations.map(\.range), [ReplayRange(first: 3, last: 5)])
    XCTAssertEqual(built.animations.map(\.animation), [slide])
    XCTAssertEqual(built.scrolls.map(\.range), [ReplayRange(first: 3, last: 4)])
    XCTAssertEqual(built.scrolls.map(\.scroll), [ReplayScroll(containerId: 9, x: 0, y: 120)])
  }

  func testAGroupWithNoSurvivingWireframeIsDropped() {
    let now = Date()
    let groups = [CapturedGroup(animations: [ReplayAnimation(keyPath: .opacity, begin: now, duration: 1, from: [0], to: [1])])]
    let captured = [CapturedWireframe(shape(1, 0, 2000, 10, 10), groups: [0])]

    let built = ReplayFrameBuilder.frame(timestamp: now, viewport: phone, screen: nil, captured: captured, groups: groups,
                                         privacy: .default, maximumWireframes: 100)

    XCTAssertTrue(built.animations.isEmpty)
  }
}

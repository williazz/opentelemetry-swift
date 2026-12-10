/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import SessionReplay
import XCTest

final class ReplayEncoderTests: XCTestCase {
  func testSnapshotFormatIsStable() {
    var masked = label(3, "secret")
    masked.text?.value = nil
    masked.text?.maskedLength = 6
    let wireframes = [
      Wireframe(id: 1, kind: .shape, frame: ReplayRect(x: 0, y: 0, width: 390, height: 844),
                background: ReplayColor(red: 255, green: 255, blue: 255), cornerRadius: 12, opacity: 0.5),
      Wireframe(id: 2, kind: .text, frame: ReplayRect(x: 16, y: 60, width: 200, height: 20),
                clip: ReplayRect(x: 0, y: 50, width: 390, height: 700),
                text: ReplayText(value: "Top \"stories\"", color: ReplayColor(red: 0, green: 0, blue: 0, alpha: 128),
                                 fontSize: 17.5, isBold: true, alignment: .center)),
      masked,
      Wireframe(id: 4, kind: .placeholder, frame: ReplayRect(x: 0, y: 100, width: 390, height: 300), label: "web"),
    ]

    let json = ReplayEncoder.snapshot(frame(wireframes), stats: ReplayCaptureStats(walks: 3, mainThreadMicros: 4500, slowestWalkMicros: 2100))

    XCTAssertEqual(json, """
    {"v":1,"ts":1700000000000,"vp":[390,844,3],"scr":"Home","wf":[\
    {"id":1,"k":"s","f":[0,0,390,844],"bg":"ffffff","cr":12,"op":0.5},\
    {"id":2,"k":"t","f":[16,60,200,20],"cl":[0,50,390,700],"t":{"v":"Top \\"stories\\"","c":"00000080","s":17.5,"b":1,"a":"c"}},\
    {"id":3,"k":"t","f":[10,10,200,20],"t":{"m":6,"c":"000000","s":17}},\
    {"id":4,"k":"p","f":[0,100,390,300],"lb":"web"}],"st":[3,4500,2100]}
    """)
  }

  func testMutationCarriesOnlyWhatChangedAndNullForWhatWasRemoved() {
    var old = shape(5, 0, 0, 100, 100)
    old.clip = ReplayRect(x: 0, y: 0, width: 50, height: 50)
    var new = old
    new.clip = nil
    new.frame.x = 4
    let mutation = WireframeDiff.mutation(from: [old], to: [new, label(6, "Hi")])
    let touches = [ReplayTouch(timestamp: Date(timeIntervalSince1970: 1_700_000_000.25), phase: .down, x: 10.4, y: 20.6)]

    let json = ReplayEncoder.mutation(mutation, timestamp: Date(timeIntervalSince1970: 1_700_000_000.5), screen: .some("Detail"),
                                      viewport: nil, touches: touches, stats: ReplayCaptureStats(walks: 1, mainThreadMicros: 9))

    XCTAssertEqual(json, """
    {"v":1,"ts":1700000000500,"scr":"Detail",\
    "add":[[5,{"id":6,"k":"t","f":[10,10,200,20],"t":{"v":"Hi","c":"000000","s":17}}]],\
    "up":[{"id":5,"f":[4,0,100,100],"cl":null}],"tch":[[1700000000250,0,10,21]],"st":[1,9,0]}
    """)
  }

  func testLineLimitsOtherThanOneAreSent() {
    var unlimited = label(1, "a")
    unlimited.text?.maximumLines = 0
    var two = label(2, "b")
    two.text?.maximumLines = 2

    let json = ReplayEncoder.snapshot(frame([unlimited, two, label(3, "c")]), stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""v":"a","c":"000000","s":17,"ln":0}"#))
    XCTAssertTrue(json.contains(#""v":"b","c":"000000","s":17,"ln":2}"#))
    XCTAssertTrue(json.contains(#""v":"c","c":"000000","s":17}"#))
  }

  func testAFontWeightIsSentOnlyWhenNotRegular() {
    var bold = label(1, "a")
    bold.text?.isBold = true
    bold.text?.weight = 700

    let json = ReplayEncoder.snapshot(frame([bold, label(2, "b")]), stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""v":"a","c":"000000","s":17,"b":1,"wt":700}"#))
    XCTAssertTrue(json.contains(#""v":"b","c":"000000","s":17}"#))
  }

  func testANumberThatOverflowsWhenRoundedIsSentAsValidJSON() throws {
    let huge = shape(1, -Double.greatestFiniteMagnitude / 2, 0, Double.greatestFiniteMagnitude, 10)

    let json = ReplayEncoder.snapshot(frame([huge]), stats: ReplayCaptureStats())

    XCTAssertFalse(json.contains("inf"))
    XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(json.utf8)))
  }

  func testAFontFamilyHintIsSentOnlyForNonDefaultFamilies() {
    var serif = label(1, "a")
    serif.text?.family = .serif

    let json = ReplayEncoder.snapshot(frame([serif, label(2, "b")]), stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""v":"a","c":"000000","s":17,"ff":"serif"}"#))
    XCTAssertTrue(json.contains(#""v":"b","c":"000000","s":17}"#))
  }

  func testColorRunsAreSentAsStartLengthAndColour() {
    var link = label(1, "Read our policy")
    link.text?.colorRuns = [ReplayText.ColorRun(start: 9, length: 6, color: ReplayColor(red: 51, green: 102, blue: 204))]

    let json = ReplayEncoder.snapshot(frame([link, label(2, "b")]), stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""v":"Read our policy","c":"000000","s":17,"sp":[[9,6,"3366cc"]]}"#))
    XCTAssertTrue(json.contains(#""v":"b","c":"000000","s":17}"#))
  }

  func testAGradientIsSentAsKindStopsLocationsAndPoints() {
    var card = shape(1, 0, 0, 100, 40)
    card.background = nil
    card.gradient = ReplayGradient(kind: .radial, colors: [ReplayColor(red: 255, green: 0, blue: 0), ReplayColor(red: 0, green: 0, blue: 255, alpha: 0)],
                                   locations: [0.25, 1], startX: 0.5, startY: 0.5, endX: 1, endY: 1)

    let json = ReplayEncoder.snapshot(frame([card]), stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#"{"id":1,"k":"s","f":[0,0,100,40],"gr":{"ty":"r","c":["ff0000","0000ff00"],"l":[0.25,1],"p":[0.5,0.5,1,1]}}"#))
  }

  func testAGradientWithTooManyStopsKeepsEvenlySpacedOnes() {
    let colors = (0 ..< 40).map { ReplayColor(red: UInt8($0), green: 0, blue: 0) }

    let gradient = ReplayGradient(colors: colors)

    XCTAssertEqual(gradient.colors.count, ReplayGradient.maximumStops)
    XCTAssertEqual(gradient.colors.first, colors.first)
    XCTAssertEqual(gradient.colors.last, colors.last)
    XCTAssertEqual(gradient.locations.first, 0)
    XCTAssertEqual(gradient.locations.last, 1)
  }

  func testARemovedGradientTravelsAsNull() {
    var old = shape(1, 0, 0, 100, 40)
    old.gradient = ReplayGradient(colors: [ReplayColor(red: 0, green: 0, blue: 0), ReplayColor(red: 255, green: 255, blue: 255)])
    var new = old
    new.gradient = nil

    let json = ReplayEncoder.mutation(WireframeDiff.mutation(from: [old], to: [new]), timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                                      screen: nil, viewport: nil, touches: [], stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""up":[{"id":1,"gr":null}]"#))
  }

  func testAPathIsSentWithItsDataFillStrokeDashAndRule() {
    var curve = shape(1, 0, 0, 100, 40)
    curve.path = ReplayPath(d: "M0 0Q50 40 100 0Z", fill: ReplayColor(red: 255, green: 0, blue: 0),
                            stroke: ReplayColor(red: 0, green: 0, blue: 255, alpha: 128), lineWidth: 2.5, dash: [4, 2], evenOdd: true)

    let json = ReplayEncoder.snapshot(frame([curve]), stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""pa":{"d":"M0 0Q50 40 100 0Z","fc":"ff0000","sc":"0000ff80","lw":2.5,"dp":[4,2],"eo":1}"#))
  }

  func testAClipPathIsSentWithItsOriginDataAndRuleAndTravelsAsNullWhenRemoved() {
    var old = shape(1, 0, 0, 100, 40)
    old.clipPath = ReplayClipPath(originX: 20, originY: 100.5, d: "M0 0L10 0L10 10Z", evenOdd: true)
    var new = old
    new.clipPath = nil

    let snapshot = ReplayEncoder.snapshot(frame([old]), stats: ReplayCaptureStats())
    let mutation = ReplayEncoder.mutation(WireframeDiff.mutation(from: [old], to: [new]), timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                                          screen: nil, viewport: nil, touches: [], stats: ReplayCaptureStats())

    XCTAssertTrue(snapshot.contains(#""cp":{"o":[20,100.5],"d":"M0 0L10 0L10 10Z","eo":1}"#))
    XCTAssertTrue(mutation.contains(#""up":[{"id":1,"cp":null}]"#))
  }

  func testAShrinkFloorAndANonTailTruncationAreSentOnlyWhenTheyApply() {
    var shrinks = label(1, "a")
    shrinks.text?.minimumScaleFactor = 0.4
    shrinks.text?.truncation = .middle
    let tail = Wireframe(id: 2, kind: .text, frame: ReplayRect(x: 0, y: 0, width: 10, height: 10),
                         text: ReplayText(value: "b", color: ReplayColor(red: 0, green: 0, blue: 0), fontSize: 17,
                                          minimumScaleFactor: 1, truncation: .tail))

    let json = ReplayEncoder.snapshot(frame([shrinks, tail]), stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""v":"a","c":"000000","s":17,"ms":0.4,"tr":"m"}"#))
  }

  func testFitIsSentOnlyForTextWhoseFrameIsItsOwnWidth() {
    var line = label(1, "a")
    line.text?.fitsFrameWidth = true

    let json = ReplayEncoder.snapshot(frame([line, label(2, "b")]), stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""v":"a","c":"000000","s":17,"fit":1}"#))
    XCTAssertTrue(json.contains(#""v":"b","c":"000000","s":17}"#))
  }

  func testAnAnimatedImageSendsItsAssetAndAnUpdateClearsIt() {
    var rock = Wireframe(id: 1, kind: .image, frame: ReplayRect(x: 0, y: 0, width: 160, height: 160), imageId: "a1")
    rock.asset = ReplayAsset(sha256: "ab12", url: "https://example.org/rock.gif", mimeType: "image/gif", loopStartMs: 1_700_000_000_123)

    let json = ReplayEncoder.snapshot(frame([rock]), stats: ReplayCaptureStats())
    var still = rock
    still.asset = nil
    let mutation = ReplayEncoder.mutation(WireframeDiff.mutation(from: [rock], to: [still]), timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                                          screen: nil, viewport: nil, touches: [], stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""ai":{"h":"ab12","u":"https://example.org/rock.gif","mt":"image/gif","st":1700000000123}"#))
    XCTAssertTrue(mutation.contains(#""up":[{"id":1,"ai":null}]"#))
  }

  func testControlCharactersAreEscaped() throws {
    let json = ReplayEncoder.snapshot(frame([label(1, "a\nb\u{1}\\")]), stats: ReplayCaptureStats())
    let body = try XCTUnwrapDictionary(JSONSerialization.jsonObject(with: Data(json.utf8)))

    XCTAssertEqual(WireDecoder.wireframes(fromSnapshot: body).first?.text?.value, "a\nb\u{1}\\")
  }

  func testResourceCarriesBase64Data() throws {
    let resource = ReplayResource(id: "abc", mimeType: "image/png", width: 2, height: 1, data: Data([1, 2, 3]))

    XCTAssertEqual(ReplayEncoder.resource(resource), #"{"v":1,"id":"abc","mt":"image/png","w":2,"h":1,"d":"AQID"}"#)
  }
}

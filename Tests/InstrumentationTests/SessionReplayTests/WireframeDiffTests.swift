/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import SessionReplay
import XCTest

final class WireframeDiffTests: XCTestCase {
  func testIdenticalListsProduceAnEmptyMutation() {
    let wireframes = [shape(1, 0, 0, 390, 844), label(2, "Top")]

    XCTAssertTrue(WireframeDiff.mutation(from: wireframes, to: wireframes).isEmpty)
  }

  func testAChangedPropertyTravelsAsAnUpdateOfThatPropertyOnly() {
    let old = [shape(1, 0, 0, 390, 844), label(2, "Top")]
    var new = old
    new[1].frame.y = 40

    let mutation = WireframeDiff.mutation(from: old, to: new)

    XCTAssertEqual(mutation.additions, [])
    XCTAssertEqual(mutation.removals, [])
    XCTAssertEqual(mutation.updates.count, 1)
    XCTAssertEqual(mutation.updates[0].id, 2)
    XCTAssertEqual(mutation.updates[0].frame, new[1].frame)
    XCTAssertTrue(mutation.updates[0].text == nil)
  }

  func testAnInsertionNamesTheWireframeBeforeIt() {
    let old = [shape(1, 0, 0, 390, 844), label(3, "Bottom")]
    let new = [shape(1, 0, 0, 390, 844), label(2, "Middle"), label(3, "Bottom")]

    let mutation = WireframeDiff.mutation(from: old, to: new)

    XCTAssertEqual(mutation.additions.map(\.previousId), [1])
    XCTAssertEqual(mutation.additions.map(\.wireframe.id), [2])
  }

  func testAWireframeMovedInPaintOrderIsRemovedAndAddedAgain() {
    let old = [shape(1, 0, 0, 10, 10), shape(2, 0, 0, 10, 10), shape(3, 0, 0, 10, 10)]
    let new = [old[2], old[0], old[1]]

    let mutation = WireframeDiff.mutation(from: old, to: new)

    XCTAssertEqual(mutation.removals, [3])
    XCTAssertEqual(mutation.additions.map(\.wireframe.id), [3])
    XCTAssertEqual(WireframeDiff.apply(mutation, to: old), new)
  }

  func testRandomEditsRebuildTheNewListExactly() {
    var generator = SeededGenerator(state: 42)
    for _ in 0 ..< 300 {
      let old = randomList(using: &generator)
      var new = old.shuffled(using: &generator).filter { _ in Int.random(in: 0 ..< 10, using: &generator) > 1 }
      for index in new.indices where Bool.random(using: &generator) {
        new[index].frame.y += Double(Int.random(in: -50 ... 50, using: &generator))
      }
      let extra = randomList(using: &generator).map { wireframe -> Wireframe in
        var copy = wireframe
        copy.id += 1000
        return copy
      }
      for wireframe in extra { new.insert(wireframe, at: Int.random(in: 0 ... new.count, using: &generator)) }

      let mutation = WireframeDiff.mutation(from: old, to: new)

      XCTAssertEqual(WireframeDiff.apply(mutation, to: old), new)
    }
  }

  func testLongestIncreasingSubsequence() {
    XCTAssertEqual(WireframeDiff.longestIncreasingSubsequence([3, 1, 2, 5, 4, 6]), [1, 2, 4, 6])
    XCTAssertEqual(WireframeDiff.longestIncreasingSubsequence([]), [])
  }

  private func randomList(using generator: inout SeededGenerator) -> [Wireframe] {
    (0 ..< Int.random(in: 0 ..< 12, using: &generator)).map { index in
      shape(Int64(index + 1), Double(index), Double(index * 10), 100, 20)
    }
  }
}

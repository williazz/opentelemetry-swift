/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

/// One screen of the coverage tour: a few samples of one component family, scored per marked region.
struct CoverageScreen {
  /// Unique, dotted: `<framework>.<family>.<screen>`, such as `uikit.controls.switch`.
  let id: String
  /// Inventory component names this screen samples (UIKit class, SwiftUI type, style or modifier
  /// name exactly as in `eval/coverage/inventory.csv`). Region ids are `<component>#<variant>`.
  let components: [String]
  /// The states the tour visits, in order. The first is entered when the screen appears.
  var states: [CoverageState] = [CoverageState("initial")]
  /// Seconds the tour holds each state.
  var hold: Double = 3.5
  let make: @MainActor () -> UIViewController
}

/// How the scenario reaches a state: the tour's Next tab, or a gesture on the device the scenario
/// performs after Next, such as tapping a menu button, given in screen points.
enum CoverageGesture: Equatable {
  case tap(x: Double, y: Double)
  case longPress(x: Double, y: Double, seconds: Double)
  case swipe(x: Double, y: Double, direction: String)
  case type(x: Double, y: Double, text: String)
}

struct CoverageState {
  let name: String
  /// Runs when the tour enters the state, with the screen's view controller.
  var enter: (@MainActor (UIViewController) -> Void)?
  /// A device gesture the scenario performs right after entering the state.
  var gesture: CoverageGesture?
  /// Overrides the screen's hold for this state.
  var hold: Double?

  init(_ name: String, gesture: CoverageGesture? = nil, hold: Double? = nil, enter: (@MainActor (UIViewController) -> Void)? = nil) {
    self.name = name
    self.enter = enter
    self.gesture = gesture
    self.hold = hold
  }
}

/// A component family's screens. Each family lives in its own file under `Families/`.
protocol CoverageFamily {
  static var name: String { get }
  @MainActor static var screens: [CoverageScreen] { get }
}

enum Catalog {
  /// Every family, in tour order. Add a family here once; its screens come from its own file.
  @MainActor static let families: [any CoverageFamily.Type] = [
    UIKitTextFamily.self,
    UIKitControlsFamily.self,
    UIKitCollectionsFamily.self,
    UIKitImagesFamily.self,
    UIKitGraphicsFamily.self,
    UIKitNavigationFamily.self,
    UIKitPresentationFamily.self,
    UIKitMediaFamily.self,
    UIKitTraitsFamily.self,
    SwiftUITextFamily.self,
    SwiftUIControlsFamily.self,
    SwiftUICollectionsFamily.self,
    SwiftUINavigationFamily.self,
    SwiftUIPresentationFamily.self,
    SwiftUIGraphicsFamily.self,
    SwiftUIAnimationFamily.self,
    SwiftUIMediaFamily.self,
    SwiftUIStylesFamily.self,
  ]

  @MainActor static func screens(matching filters: [String]) -> [(family: String, screen: CoverageScreen)] {
    let all = families.flatMap { family in family.screens.map { (family: family.name, screen: $0) } }
    guard !filters.isEmpty else { return all }
    return all.filter { entry in filters.contains { entry.family == $0 || entry.screen.id.hasPrefix($0) } }
  }

  /// `{"families": [{"name", "screens": [{"id", "components", "hold", "states": [...]}]}]}`.
  @MainActor static func json() -> String {
    func gesture(_ g: CoverageGesture?) -> Any {
      switch g {
      case nil: return NSNull()
      case let .tap(x, y)?: return ["action": "tap", "x": x, "y": y]
      case let .longPress(x, y, s)?: return ["action": "long-press", "x": x, "y": y, "seconds": s]
      case let .swipe(x, y, d)?: return ["action": "swipe", "x": x, "y": y, "direction": d]
      case let .type(x, y, t)?: return ["action": "type", "x": x, "y": y, "text": t]
      }
    }
    let body: [String: Any] = ["families": families.map { family in
      ["name": family.name, "screens": family.screens.map { screen in
        ["id": screen.id, "components": screen.components, "hold": screen.hold,
         "states": screen.states.map { ["name": $0.name, "hold": $0.hold ?? screen.hold, "gesture": gesture($0.gesture)] }]
      }]
    }]
    let data = try! JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    return String(decoding: data, as: UTF8.self)
  }

  /// Prints the catalog to stdout as `COVERAGE_CATALOG <json>`.
  @MainActor static func dump() {
    print("COVERAGE_CATALOG " + json())
    fflush(stdout)
  }
}

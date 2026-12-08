/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

enum UIKitControlsFamily: CoverageFamily {
  static let name = "UIKitControls"

  static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "uikit.controls.switch", components: ["UISwitch"]) {
        SampleGridViewController("UISwitch", [
          Sample(id: "UISwitch#off", caption: "off", height: 40) { UISwitch() },
          Sample(id: "UISwitch#on", caption: "on", height: 40) { let s = UISwitch(); s.isOn = true; return s },
          Sample(id: "UISwitch#tint", caption: "onTintColor orange", height: 40) {
            let s = UISwitch(); s.isOn = true; s.onTintColor = .systemOrange; return s
          },
          Sample(id: "UISwitch#disabled", caption: "disabled", height: 40) { let s = UISwitch(); s.isOn = true; s.isEnabled = false; return s },
        ])
      },
    ]
  }
}

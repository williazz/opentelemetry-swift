/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI

enum SwiftUIControlsFamily: CoverageFamily {
  static let name = "SwiftUIControls"

  static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.controls.toggle", components: ["Toggle", "SwitchToggleStyle", "ButtonToggleStyle"]) {
        hosting(SampleGrid("Toggle", [
          SUISample("Toggle#off", "switch off", height: 40) { Toggle("Wi-Fi", isOn: .constant(false)) },
          SUISample("Toggle#on", "switch on", height: 40) { Toggle("Wi-Fi", isOn: .constant(true)) },
          SUISample("SwitchToggleStyle#tint", "tint orange", height: 40) { Toggle("Tint", isOn: .constant(true)).toggleStyle(.switch).tint(.orange) },
          SUISample("ButtonToggleStyle#on", "button style", height: 40) { Toggle("Bold", isOn: .constant(true)).toggleStyle(.button) },
        ]))
      },
    ]
  }
}

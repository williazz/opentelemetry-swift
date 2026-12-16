/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import ProbeKitA
import ProbeKitB
import ProbeKitC
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?

  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    Telemetry.start()
    let controller = UIViewController()
    controller.view.backgroundColor = .systemTeal
    let label = UILabel()
    label.text = "IOProbe \(ProbeKitA.value() + ProbeKitB.value() + ProbeKitC.value())"
    label.sizeToFit()
    label.center = CGPoint(x: 160, y: 200)
    controller.view.addSubview(label)
    window = UIWindow(frame: UIScreen.main.bounds)
    window?.rootViewController = controller
    window?.makeKeyAndVisible()
    Scenarios.run()
    return true
  }
}

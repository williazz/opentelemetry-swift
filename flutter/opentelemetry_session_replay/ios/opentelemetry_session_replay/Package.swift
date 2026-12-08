// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "opentelemetry_session_replay",
  platforms: [
    .iOS("15.0"),
  ],
  products: [
    .library(name: "opentelemetry-session-replay", targets: ["opentelemetry_session_replay"]),
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework"),
    // The app's own reference to opentelemetry-swift must name the same revision.
    .package(url: "https://github.com/williazz/opentelemetry-swift.git", revision: "fb93a9aa7f50a2f148da724b12e5e27a8ba530aa"),
  ],
  targets: [
    .target(
      name: "opentelemetry_session_replay",
      dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework"),
        .product(name: "SessionReplay", package: "opentelemetry-swift"),
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy"),
      ]
    ),
  ]
)

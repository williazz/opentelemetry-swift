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
    .package(url: "https://github.com/williazz/opentelemetry-swift.git", revision: "9a88d63a5add0080e13ede8ba6eac5f636d1f371"),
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

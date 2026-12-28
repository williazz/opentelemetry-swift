// swift-tools-version:6.2

import PackageDescription

// Packages OpenTelemetryAgent and its auto-start as one dynamic framework, which a simulator app
// that was never built with the SDK loads through DYLD_INSERT_LIBRARIES. See README.md.
let package = Package(
  name: "OpenTelemetryAgentInjection",
  platforms: [.iOS(.v15)],
  products: [
    .library(name: "OpenTelemetryAgentInjectable", type: .dynamic, targets: ["OpenTelemetryAgentInjectable"]),
  ],
  dependencies: [
    .package(name: "opentelemetry-swift", path: "../..", traits: ["CrashReporting"]),
  ],
  targets: [
    .target(
      name: "OpenTelemetryAgentInjectable",
      dependencies: [
        .product(name: "OpenTelemetryAgentAutoStart", package: "opentelemetry-swift"),
      ]
    ),
  ]
)

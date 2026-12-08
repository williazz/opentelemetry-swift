// swift-tools-version:6.2
// SessionReplayBootstrap: OpenTelemetry session replay as one dynamic framework with a C entry
// point, for apps that can't take a Swift package: .NET MAUI, NativeScript, Unity and the like.
// build-xcframework.sh sets the SDK revision below.

import PackageDescription

let package = Package(
  name: "SessionReplayBootstrap",
  platforms: [.iOS(.v15)],
  products: [
    .library(name: "SessionReplayBootstrap", type: .dynamic, targets: ["SessionReplayBootstrapCore"]),
  ],
  dependencies: [
    .package(url: "https://github.com/williazz/opentelemetry-swift.git",
             revision: "6d1f1fa0633eaef43f3028fb21e7f82ddab6d9cc"),
  ],
  targets: [
    .target(
      name: "SessionReplayBootstrapCore",
      dependencies: [
        .product(name: "OpenTelemetryApi", package: "opentelemetry-swift"),
        .product(name: "OpenTelemetrySdk", package: "opentelemetry-swift"),
        .product(name: "OpenTelemetryProtocolExporterHTTP", package: "opentelemetry-swift"),
        .product(name: "Sessions", package: "opentelemetry-swift"),
        .product(name: "SessionReplay", package: "opentelemetry-swift"),
      ],
      path: "Sources/SessionReplayBootstrap",
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
  ]
)

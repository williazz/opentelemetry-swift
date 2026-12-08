// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "otel_eval_telemetry",
  platforms: [
    .iOS("15.0"),
  ],
  products: [
    .library(name: "otel-eval-telemetry", targets: ["otel_eval_telemetry"]),
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework"),
    .package(url: "https://github.com/williazz/opentelemetry-swift.git", revision: "SDK_REVISION"),
  ],
  targets: [
    .target(
      name: "otel_eval_telemetry",
      dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework"),
        .product(name: "OpenTelemetryApi", package: "opentelemetry-swift"),
        .product(name: "OpenTelemetrySdk", package: "opentelemetry-swift"),
        .product(name: "OpenTelemetryProtocolExporterHTTP", package: "opentelemetry-swift"),
        .product(name: "Sessions", package: "opentelemetry-swift"),
        .product(name: "SessionReplay", package: "opentelemetry-swift"),
      ]
    ),
  ]
)

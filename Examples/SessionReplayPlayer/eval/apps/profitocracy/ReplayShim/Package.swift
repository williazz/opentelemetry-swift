// swift-tools-version:6.0
import PackageDescription

let package = Package(
  name: "ReplayShim",
  platforms: [.iOS(.v15)],
  products: [
    .library(name: "ReplayShim", type: .dynamic, targets: ["ReplayShim"])
  ],
  dependencies: [
    .package(url: "https://github.com/williazz/opentelemetry-swift.git", revision: "c614f6f2b480cf03f61834266440bb8ad2de5332")
  ],
  targets: [
    .target(
      name: "ReplayShim",
      dependencies: [
        .product(name: "OpenTelemetryApi", package: "opentelemetry-swift"),
        .product(name: "OpenTelemetrySdk", package: "opentelemetry-swift"),
        .product(name: "OpenTelemetryProtocolExporterHTTP", package: "opentelemetry-swift"),
        .product(name: "Sessions", package: "opentelemetry-swift"),
        .product(name: "SessionReplay", package: "opentelemetry-swift")
      ]
    )
  ],
  swiftLanguageModes: [.v5]
)

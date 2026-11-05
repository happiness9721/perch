// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "perch",
  defaultLocalization: "en",
  platforms: [
    .macOS(.v13)
  ],
  products: [
    .executable(name: "perch", targets: ["PerchCLI"]),
    .library(name: "PerchCore", targets: ["PerchCore"]),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0")
  ],
  targets: [
    .target(
      name: "PerchCore",
      dependencies: [
        .product(name: "ArgumentParser", package: "swift-argument-parser")
      ],
      resources: [
        .process("Resources")
      ]
    ),
    .executableTarget(
      name: "PerchCLI",
      dependencies: [
        "PerchCore",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ]
    ),
    .testTarget(
      name: "PerchCoreTests",
      dependencies: [
        "PerchCore"
      ]
    ),
    .testTarget(
      name: "PerchTests",
      dependencies: [
        "PerchCore",
        "PerchCLI",
      ]
    ),
  ]
)

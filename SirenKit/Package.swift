// swift-tools-version: 6.2

import PackageDescription

let package = Package(
  name: "SirenKit",
  platforms: [
    .iOS(.v17),
    .watchOS(.v10),
    .tvOS(.v17),
  ],
  products: [
    .library(
      name: "SirenKit",
      targets: ["SirenKit", "SirenInk"]
    )
  ],
  dependencies: [
    .package(path: "../API"),
    .package(path: "../Models"),
  ],
  targets: [
    .target(
      name: "SirenKit",
      dependencies: [
        .product(name: "API", package: "API"),
        .product(name: "Models", package: "Models"),
      ]
    ),
    // Works on every pixel of a cover. Unoptimized, a full-width cover takes 20 seconds, so it's
    // optimized in Debug builds too.
    .target(
      name: "SirenInk",
      swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]
    ),
    .testTarget(name: "SirenKitTests", dependencies: ["SirenKit"]),
  ]
)

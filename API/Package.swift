// swift-tools-version: 6.2

import PackageDescription

let package = Package(
  name: "API",
  platforms: [.iOS(.v17), .watchOS(.v10), .tvOS(.v17)],  // SIREN: tvOS for the Apple TV app
  products: [
    .library(
      name: "API",
      targets: ["API"]
    )
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-log.git", exact: "1.18.0"),
    .package(url: "https://github.com/auth0/SimpleKeychain.git", exact: "1.4.0"),
    .package(url: "https://github.com/kean/Nuke.git", exact: "14.0.0"),
    .package(url: "https://github.com/kean/Pulse.git", exact: "5.2.3"),
  ],
  targets: [
    .target(
      name: "API",
      dependencies: [
        .product(name: "Logging", package: "swift-log"),
        .product(name: "SimpleKeychain", package: "SimpleKeychain"),
        .product(name: "NukeUI", package: "Nuke"),
        .product(name: "Pulse", package: "Pulse"),
      ],
    ),
    // SIREN: the services aren't Sendable, and the app that calls them builds in Swift 5 mode too
    .testTarget(
      name: "APITests",
      dependencies: ["API", .product(name: "Logging", package: "swift-log")],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
  ]
)

// swift-tools-version: 6.0

// The iOS app, built with xtool (`xtool dev build` / `xtool dev`) -- see
// README.md. The game logic lives in the DotsCore package next to this
// file so it can be tested on Linux without the iOS SDK.

import PackageDescription

let package = Package(
  name: "DotsBoxes",
  platforms: [
    .iOS(.v17),
    .macOS(.v14),
  ],
  products: [
    // An xtool project should contain exactly one library product,
    // representing the main app.
    .library(name: "DotsBoxes", targets: ["DotsBoxes"]),
  ],
  dependencies: [
    .package(path: "DotsCore"),
  ],
  targets: [
    .target(
      name: "DotsBoxes",
      dependencies: [.product(name: "DotsCore", package: "DotsCore")]
    ),
  ]
)

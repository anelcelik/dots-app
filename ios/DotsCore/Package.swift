// swift-tools-version: 6.0

// The app's game logic, kept free of UIKit/SwiftUI so it builds and tests
// on Linux too: `swift test` from this folder. The app package one level
// up (../Package.swift) depends on it by path.

import PackageDescription

let package = Package(
  name: "DotsCore",
  platforms: [
    .iOS(.v17),
    .macOS(.v14),
  ],
  products: [
    .library(name: "DotsCore", targets: ["DotsCore"]),
  ],
  targets: [
    .target(name: "DotsCore"),
    .testTarget(name: "DotsCoreTests", dependencies: ["DotsCore"]),
  ]
)

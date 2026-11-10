// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "DevPilotCore",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "DevPilotCore", targets: ["DevPilotCore"])
  ],
  dependencies: [
    // Yams 6.2.2, MIT. Exact release source verified in DP-02 research/yams.md.
    .package(
      url: "https://github.com/jpsim/Yams.git", revision: "a27b21e0c81c5bf42049b897a62aaf387e80f279"
    )
  ],
  targets: [
    .target(name: "DevPilotCore", dependencies: [.product(name: "Yams", package: "Yams")]),
    .executableTarget(name: "ProcessFixture", path: "Tests/ProcessFixture"),
    .testTarget(name: "DevPilotCoreTests", dependencies: ["DevPilotCore", "ProcessFixture"]),
  ]
)

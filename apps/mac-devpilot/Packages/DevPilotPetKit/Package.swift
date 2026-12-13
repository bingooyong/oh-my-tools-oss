// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "DevPilotPetKit",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "DevPilotPetCore", targets: ["DevPilotPetCore"]),
    .library(name: "DevPilotPetUI", targets: ["DevPilotPetUI"]),
  ],
  targets: [
    .target(
      name: "DevPilotPetCore",
      resources: [.copy("Resources/Pets")]
    ),
    .target(
      name: "DevPilotPetUI",
      dependencies: ["DevPilotPetCore"]
    ),
    .testTarget(
      name: "DevPilotPetKitTests",
      dependencies: ["DevPilotPetCore", "DevPilotPetUI"],
      resources: [.copy("Fixtures")]
    ),
  ]
)

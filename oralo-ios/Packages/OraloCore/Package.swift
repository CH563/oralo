// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OraloCore",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "OraloCore", targets: ["OraloCore"]),
        .library(name: "OraloServices", targets: ["OraloServices"])
    ],
    targets: [
        .target(name: "OraloCore"),
        .testTarget(name: "OraloCoreTests", dependencies: ["OraloCore"]),
        .target(name: "OraloServices", dependencies: ["OraloCore"], resources: [.process("Resources")]),
        .testTarget(name: "OraloServicesTests", dependencies: ["OraloServices"])
    ]
)

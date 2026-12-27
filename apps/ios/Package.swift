// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MaimoniCore",
    platforms: [.macOS(.v14), .iOS("26.0")],
    targets: [
        .target(name: "MaimoniCore", path: "Maimoni/Core"),
        .testTarget(name: "CoreTests", dependencies: ["MaimoniCore"], path: "Tests")
    ]
)

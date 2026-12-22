// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RideCurrentCore",
    platforms: [.iOS(.v15), .macOS(.v13)],
    products: [
        .library(name: "RideCurrentCore", targets: ["RideCurrentCore"])
    ],
    targets: [
        .target(name: "RideCurrentCore"),
        .testTarget(name: "RideCurrentCoreTests", dependencies: ["RideCurrentCore"])
    ]
)
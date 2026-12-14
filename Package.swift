// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SmartRadioPlayer",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "SmartRadioPlayer", targets: ["SmartRadioPlayer"]),
        .library(name: "SmartRadioCore", targets: ["SmartRadioCore"]),
    ],
    targets: [
        .target(name: "SmartRadioCore"),
        .executableTarget(name: "SmartRadioPlayer", dependencies: ["SmartRadioCore"]),
        .testTarget(name: "SmartRadioCoreTests", dependencies: ["SmartRadioCore"]),
    ]
)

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
        // stb_vorbis (Public Domain/MIT): Vorbis-Decoder, den iOS nicht mitbringt. stb_vorbis.c wird über StbVorbis.c übersetzt.
        .target(name: "CStbVorbis", exclude: ["stb_vorbis.c"]),
        .target(name: "SmartRadioCore", dependencies: ["CStbVorbis"]),
        .executableTarget(name: "SmartRadioPlayer", dependencies: ["SmartRadioCore"]),
        .testTarget(name: "SmartRadioCoreTests", dependencies: ["SmartRadioCore"]),
    ]
)

// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SpeechModel", platforms: [.macOS(.v14)],
    dependencies: [.package(name: "SmartRadioPlayer", path: "../..")],
    targets: [.executableTarget(name: "SpeechModel", dependencies: [.product(name: "SmartRadioCore", package: "SmartRadioPlayer")])]
)

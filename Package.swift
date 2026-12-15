// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Saybar",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "SaybarCore"),
        .executableTarget(
            name: "Saybar", dependencies: ["SaybarCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "SaybarCoreTests", dependencies: ["SaybarCore"]),
    ]
)

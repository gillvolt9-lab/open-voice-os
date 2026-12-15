// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OpenVoiceOS",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "OpenVoiceCore"),
        .executableTarget(
            name: "OpenVoice", dependencies: ["OpenVoiceCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "OpenVoiceCoreTests", dependencies: ["OpenVoiceCore"]),
    ]
)

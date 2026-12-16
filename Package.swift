// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZFight",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "ZFight",
            path: "Sources/ZFight",
            resources: [.copy("Resources/theme.json"), .copy("Resources/models.json")]
        ),
        .testTarget(
            name: "ZFightTests",
            dependencies: ["ZFight"],
            path: "Tests/ZFightTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)

// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "pliw-notch",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "pliw-notch",
            targets: ["PliwNotch"]
        )
    ],
    dependencies: [],
    targets: [
        .target(
            name: "PliwNotchCore",
            path: "Sources/PliwNotchCore"
        ),
        .executableTarget(
            name: "PliwNotch",
            dependencies: ["PliwNotchCore"],
            path: "Sources/PliwNotch"
        ),
        .testTarget(
            name: "PliwNotchCoreTests",
            dependencies: ["PliwNotchCore"],
            path: "Tests/PliwNotchCoreTests"
        )
    ]
)

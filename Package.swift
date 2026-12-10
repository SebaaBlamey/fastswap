// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "FastSwap",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FastSwapCore"),
        .executableTarget(
            name: "FastSwap",
            dependencies: ["FastSwapCore"],
            linkerSettings: [
                .unsafeFlags(["-F/System/Library/PrivateFrameworks"]),
                .linkedFramework("SkyLight"),
            ]
        ),
        .testTarget(name: "FastSwapCoreTests", dependencies: ["FastSwapCore"]),
    ],
    swiftLanguageModes: [.v5]
)

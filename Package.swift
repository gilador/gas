// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "UsageCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UsageCore", targets: ["UsageCore"]),
        .library(name: "UsageEngine", targets: ["UsageEngine"]),
        .executable(name: "gas-engine", targets: ["gas-engine"])
    ],
    targets: [
        .target(name: "UsageCore"),
        .target(name: "UsageEngine", dependencies: ["UsageCore"]),
        .executableTarget(name: "gas-engine", dependencies: ["UsageEngine"]),
        .testTarget(
            name: "UsageCoreTests",
            dependencies: ["UsageCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "UsageEngineTests",
            dependencies: ["UsageEngine", "UsageCore"],
            exclude: ["Fixtures"]
        )
    ]
)

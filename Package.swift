// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OpenNotchy",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "OpenNotchy", targets: ["OpenNotchy"]),
        .library(name: "OpenNotchyCore", targets: ["OpenNotchyCore"]),
        .library(name: "IslandShell", targets: ["IslandShell"]),
        .library(name: "MediaAudioModule", targets: ["MediaAudioModule"]),
        .library(name: "ProductivityModule", targets: ["ProductivityModule"]),
        .library(name: "DevAIToolsModule", targets: ["DevAIToolsModule"]),
        .library(name: "FaceUnlockModule", targets: ["FaceUnlockModule"])
    ],
    targets: [
        .target(
            name: "OpenNotchyCore",
            dependencies: []
        ),
        .target(
            name: "IslandShell",
            dependencies: ["OpenNotchyCore"]
        ),
        .target(
            name: "MediaAudioModule",
            dependencies: ["OpenNotchyCore"]
        ),
        .target(
            name: "ProductivityModule",
            dependencies: ["OpenNotchyCore"]
        ),
        .target(
            name: "DevAIToolsModule",
            dependencies: ["OpenNotchyCore"]
        ),
        .target(
            name: "FaceUnlockModule",
            dependencies: ["OpenNotchyCore"]
        ),
        .executableTarget(
            name: "OpenNotchy",
            dependencies: [
                "OpenNotchyCore",
                "IslandShell",
                "MediaAudioModule",
                "ProductivityModule",
                "DevAIToolsModule",
                "FaceUnlockModule"
            ]
        ),
        .testTarget(
            name: "OpenNotchyCoreTests",
            dependencies: ["OpenNotchyCore"]
        ),
        .testTarget(
            name: "IslandShellTests",
            dependencies: ["IslandShell", "OpenNotchyCore"]
        ),
        .testTarget(
            name: "MediaAudioModuleTests",
            dependencies: ["MediaAudioModule", "OpenNotchyCore"]
        ),
        .testTarget(
            name: "ProductivityModuleTests",
            dependencies: ["ProductivityModule", "OpenNotchyCore"]
        ),
        .testTarget(
            name: "DevAIToolsModuleTests",
            dependencies: ["DevAIToolsModule", "OpenNotchyCore"]
        ),
        .testTarget(
            name: "FaceUnlockModuleTests",
            dependencies: ["FaceUnlockModule", "OpenNotchyCore"]
        )
    ]
)

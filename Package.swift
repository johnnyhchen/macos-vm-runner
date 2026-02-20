// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "macos-vm-runner",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "VMRunnerCore", targets: ["VMRunnerCore"]),
        .executable(name: "vmctl", targets: ["vmctl"]),
        .executable(name: "VMViewer", targets: ["VMViewer"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
    ],
    targets: [
        .target(name: "VMRunnerCore"),
        .executableTarget(
            name: "vmctl",
            dependencies: [
                "VMRunnerCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .executableTarget(
            name: "VMViewer",
            dependencies: [
                "VMRunnerCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .testTarget(
            name: "VMRunnerCoreTests",
            dependencies: ["VMRunnerCore"]
        ),
    ]
)

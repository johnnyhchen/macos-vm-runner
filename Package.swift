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
        .executable(name: "VMHeadlessRunner", targets: ["VMHeadlessRunner"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        .package(url: "https://github.com/royalapplications/royalvnc.git", branch: "main"),
    ],
    targets: [
        .target(name: "VMRunnerCore"),
        .executableTarget(
            name: "vmctl",
            dependencies: [
                "VMRunnerCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "RoyalVNCKit", package: "royalvnc"),
            ]
        ),
        .executableTarget(
            name: "VMViewer",
            dependencies: [
                "VMRunnerCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .executableTarget(
            name: "VMHeadlessRunner",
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

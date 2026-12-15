// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KuLyric",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "KuLyricCore", targets: ["KuLyricCore"]),
        .executable(name: "KuLyric", targets: ["KuLyricApp"])
    ],
    targets: [
        .target(
            name: "KuLyricCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedLibrary("z")
            ]
        ),
        .executableTarget(
            name: "KuLyricApp",
            dependencies: ["KuLyricCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "KuLyricCoreTests",
            dependencies: ["KuLyricCore"]
        ),
        .testTarget(
            name: "KuLyricAppTests",
            dependencies: ["KuLyricApp", "KuLyricCore"]
        )
    ]
)

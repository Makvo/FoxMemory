// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FoxMemory",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "FoxMemory", targets: ["FoxMemory"])
    ],
    targets: [
        .executableTarget(
            name: "FoxMemory",
            path: "Sources/FoxMemory",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("Security"),
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVKit"),
                .linkedFramework("Network"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics")
            ]
        )
    ]
)

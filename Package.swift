// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PerduraClips",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "PerduraClips",
            path: "Sources/PerduraClips",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
            ]
        ),
        .testTarget(
            name: "PerduraClipsTests",
            dependencies: ["PerduraClips"],
            path: "Tests/PerduraClipsTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

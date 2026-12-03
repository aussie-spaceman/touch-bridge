// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TouchBridge",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "TouchBridge",
            path: "Sources/TouchBridge",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
            ]
        ),
    ]
)

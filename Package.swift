// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FanShot",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "FanShot", targets: ["FanShot"])
    ],
    targets: [
        .executableTarget(
            name: "FanShot",
            path: "Sources/FanShot",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("CoreImage"),
                .linkedFramework("Carbon"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LapisApple",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "LapisKit", targets: ["LapisKit"]),
        .library(name: "LapisIOS", targets: ["LapisIOS"]),
        .executable(name: "LapisMac", targets: ["LapisMac"]),
    ],
    targets: [
        .target(
            name: "LapisKit",
            path: "Sources/LapisKit"
        ),
        .target(
            name: "LapisIOS",
            dependencies: ["LapisKit"],
            path: "Sources/LapisIOS"
        ),
        .executableTarget(
            name: "LapisMac",
            dependencies: ["LapisKit"],
            path: "Sources/LapisMac"
        ),
        .testTarget(
            name: "LapisKitTests",
            dependencies: ["LapisKit"],
            path: "Tests/LapisKitTests"
        ),
    ]
)

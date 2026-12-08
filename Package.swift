// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "nodecode-swift",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
        .tvOS(.v16),
        .watchOS(.v9),
        .visionOS(.v1)
    ],
    products: [
        .library(
            name: "Nodecode",
            targets: ["Nodecode"]
        )
    ],
    targets: [
        .target(
            name: "Nodecode",
            path: "Sources/Nodecode"
        ),
        .testTarget(
            name: "NodecodeTests",
            dependencies: ["Nodecode"],
            path: "Tests/NodecodeTests"
        )
    ]
)

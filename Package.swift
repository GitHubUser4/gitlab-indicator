// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GitLabIndicator",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "GitLabIndicator", targets: ["GitLabIndicator"]),
        .library(name: "GitLabIndicatorCore", targets: ["GitLabIndicatorCore"])
    ],
    targets: [
        .target(
            name: "GitLabIndicatorCore"
        ),
        .executableTarget(
            name: "GitLabIndicator",
            dependencies: ["GitLabIndicatorCore"]
        ),
        .testTarget(
            name: "GitLabIndicatorCoreTests",
            dependencies: ["GitLabIndicatorCore"]
        )
    ]
)

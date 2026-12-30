// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "F1GP65",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../BBCGameKit"),
    ],
    targets: [
        .target(
            name: "F1GP65Core",
            resources: [.copy("Resources")]
        ),
        .executableTarget(
            name: "F1GP65App",
            dependencies: [
                "F1GP65Core",
                .product(name: "BBCAppShell", package: "BBCGameKit"),
                .product(name: "BBCController", package: "BBCGameKit"),
                .product(name: "BBCFrame", package: "BBCGameKit"),
                .product(name: "BBCIconMask", package: "BBCGameKit"),
            ]
        ),
        .testTarget(
            name: "F1GP65CoreTests",
            dependencies: ["F1GP65Core"]
        ),
    ]
)

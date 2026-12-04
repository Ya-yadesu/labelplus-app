// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "LabelPlusMacOS",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(
            name: "LabelPlusApp",
            targets: ["LabelPlusApp"]
        ),
    ],
    dependencies: [
        .package(path: "Packages/LabelPlusEngine"),
    ],
    targets: [
        .executableTarget(
            name: "LabelPlusApp",
            dependencies: [
                .product(name: "LabelPlusEngine", package: "LabelPlusEngine"),
            ],
            path: "Sources/LabelPlusApp",
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "LabelPlusAppTests",
            dependencies: [
                .product(name: "LabelPlusEngine", package: "LabelPlusEngine"),
            ],
            path: "Tests/LabelPlusAppTests"
        ),
    ]
)

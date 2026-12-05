// swift-tools-version: 5.10
import Foundation
import PackageDescription

let infoPlistPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Sources/LabelPlusApp/Info.plist")
    .path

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
            exclude: [
                "Info.plist",
            ],
            resources: [
                .process("Resources"),
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlistPath,
                ]),
            ]
        ),
        .testTarget(
            name: "LabelPlusAppTests",
            dependencies: [
                "LabelPlusApp",
                .product(name: "LabelPlusEngine", package: "LabelPlusEngine"),
            ],
            path: "Tests/LabelPlusAppTests"
        ),
    ]
)

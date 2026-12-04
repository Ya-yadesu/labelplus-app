// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "LabelPlusEngine",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "LabelPlusEngine",
            targets: ["LabelPlusEngine"]
        ),
    ],
    targets: [
        .binaryTarget(
            name: "labelplus_engineFFI",
            path: "Artifacts/labelplus_engineFFI.xcframework"
        ),
        .target(
            name: "LabelPlusEngine",
            dependencies: ["labelplus_engineFFI"],
            path: "Sources/LabelPlusEngine"
        ),
    ]
)

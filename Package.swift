// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FireSiXCoreValidation",
    platforms: [.macOS(.v13)],
    products: [],
    targets: [
        .target(
            name: "FireSiXCore",
            path: "ThreeOneOSFive/helpers",
            sources: ["PatchProjectModels.swift", "PatchTransaction.swift", "PatchPackageCodec.swift", "PatchWorkspaceService.swift"]
        ),
        .testTarget(
            name: "FireSiXCoreTests",
            dependencies: ["FireSiXCore"],
            path: "Tests/FireSiXCoreTests"
        )
    ]
)

// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FireSiXPatchBuilderTest",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "firesix-patch-test", targets: ["FireSiXPatchTest"])
    ],
    targets: [
        .executableTarget(
            name: "FireSiXPatchTest",
            path: "ThreeOneOSFive/helpers",
            sources: [
                "PatchPackageCodec.swift",
                "PatchProjectModels.swift",
                "PatchBuilderTestHarnessMain.swift"
            ]
        )
    ]
)

// swift-tools-version: 6.0
import PackageDescription
// AetherEngine 7.83.1; local pinned dependencies for Vesper. SMB, CLI, examples and tests are omitted.
// Optional components stay off, as upstream ships them: no package traits are declared, so code behind
// `TrueHDObjectAudio`, `DTSXObjectAudio`, `DualLayerDolbyVision`, `DolbyVisionFelCurves` and
// `DolbyVisionStillReshaping` is not compiled and LibTrueHD is not needed.
let package = Package(name: "AetherEngine", platforms: [.iOS(.v18)],
    products: [.library(name: "AetherEngine", targets: ["AetherEngine"])],
    dependencies: [.package(path: "../FFmpegBuild"), .package(path: "../LibDovi")],
    targets: [
        .target(
            name: "AetherEngine",
            dependencies: [
                .product(name: "AetherFFmpegBuild", package: "FFmpegBuild"),
                .product(name: "Dovi", package: "LibDovi"),
            ],
            // Silent E-AC-3 Atmos that `AtmosOutputActivator` loops beside an APAC track on tvOS.
            resources: [
                .copy("Resources/silent-atmos.mp4"),
                .copy("Resources/PrivacyInfo.xcprivacy"),
            ],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("AudioToolbox"),
            ]
        )
    ])

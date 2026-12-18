// swift-tools-version: 6.4
import PackageDescription

// Local sideload builds compile the app module file by file, so a release build recompiles only
// what changed instead of re-optimising all of it together. Other builds keep whole-module
// optimisation.
let incrementalRelease = Context.environment["VESPER_INCREMENTAL_RELEASE"] == "1"
let incrementalFlags = ["-no-whole-module-optimization", "-incremental"]
let appSettings: [SwiftSetting] =
    [.enableUpcomingFeature("StrictConcurrency")]
    + (incrementalRelease ? [.unsafeFlags(incrementalFlags, .when(configuration: .release))] : [])
// The same builds drop debug information and local symbols as they link, since the IPA's
// stripping step can't safely rewrite binaries from this linker.
let stripFlags = ["-Xlinker", "-S", "-Xlinker", "-x"]
let strippedRelease: [LinkerSetting] =
    incrementalRelease ? [.unsafeFlags(stripFlags, .when(configuration: .release))] : []

let package = Package(
    name: "Vesper", platforms: [.iOS("27.0")],
    products: [
        .library(name: "Vesper", targets: ["Vesper"]),
        .library(name: "VesperWidgets", targets: ["VesperWidgets"]),
    ],
    dependencies: [
        .package(path: "Core"),
        .package(path: "Packages/UsenetEngine"),
        .package(path: "Packages/DownloadEngine"),
        .package(path: "Packages/PAR2Kit"),
        .package(path: "Packages/Unrar"),
        .package(path: "Dependencies/AetherEngine"),
    ],
    targets: [
        .target(
            name: "Vesper",
            dependencies: [
                .product(name: "VesperCore", package: "Core"),
                .product(name: "UsenetEngine", package: "UsenetEngine"),
                .product(name: "DownloadEngine", package: "DownloadEngine"),
                .product(name: "PAR2Kit", package: "PAR2Kit"),
                .product(name: "Unrar", package: "Unrar"),
                .product(name: "AetherEngine", package: "AetherEngine"),
            ],
            path: "Vesper",
            exclude: [
                "Info.plist", "PrivacyInfo.xcprivacy", "Assets.xcassets", "Resources", "VesperIcon.icon",
                "Vesper.entitlements",
            ],
            swiftSettings: appSettings, linkerSettings: strippedRelease),
        .target(
            name: "VesperWidgets", path: "VesperWidgets",
            exclude: ["Info.plist", "VesperWidgets.entitlements"],
            swiftSettings: [.enableUpcomingFeature("StrictConcurrency")],
            // Extensions start in Foundation's _NSExtensionMain, which then runs the @main code in
            // `_main`. Nothing else references it, so without this the linker drops the widgets.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-u", "-Xlinker", "_main"])] + strippedRelease),
    ],
    swiftLanguageModes: [.v5]
)

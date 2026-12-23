// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "UsenetEngine", platforms: [.iOS(.v26), .macOS(.v14)],
    products: [
        .library(name: "UsenetEngine", targets: ["UsenetEngine"]),
        .library(name: "UsenetWire", targets: ["UsenetWire"]),
    ],
    targets: [
        .target(
            name: "CUsenetCrypto",
            linkerSettings: [.linkedLibrary(":libcrypto.so.3", .when(platforms: [.linux]))]),
        // NNTP framing, yEnc and CRC-32, which DownloadEngine uses too.
        .target(name: "UsenetWire", dependencies: ["CUsenetCrypto"]),
        .target(name: "UsenetEngine", dependencies: ["CUsenetCrypto", "UsenetWire"]),
    ])

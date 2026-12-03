// swift-tools-version:5.9
import Foundation
import PackageDescription

let clickyInfoPlist = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Sources/ClickyOSS/Info.plist")
    .path

let package = Package(
    name: "OverlayRenderEngine",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ORE", targets: ["ORE"]),
        .executable(name: "ore-demo", targets: ["ore-demo"]),
        .executable(name: "clicky-oss", targets: ["clicky-oss"]),
    ],
    targets: [
        .target(name: "ORE", resources: [.copy("Resources/Fonts"), .copy("Resources/Sounds"), .copy("Resources/UI")]),
        .executableTarget(name: "ore-demo", dependencies: ["ORE"]),
        .executableTarget(
            name: "clicky-oss",
            path: "Sources/ClickyOSS",
            exclude: ["Info.plist", "LICENSE", "NOTICE.md"],
            linkerSettings: [
                // Embed permission metadata in the CLI executable for macOS TCC.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist", "-Xlinker", clickyInfoPlist]),
            ]
        ),
    ],
    swiftLanguageVersions: [.v5]
)

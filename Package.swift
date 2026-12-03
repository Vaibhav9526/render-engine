// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OverlayRenderEngine",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ORE", targets: ["ORE"]),
        .library(name: "ORECursor", targets: ["ORECursor"]),
        .executable(name: "ore-demo", targets: ["ore-demo"]),
    ],
    targets: [
        .target(name: "ORECursor"),
        .target(name: "ORE", dependencies: ["ORECursor"], resources: [.copy("Resources/Fonts"), .copy("Resources/Sounds"), .copy("Resources/UI")]),
        .executableTarget(name: "ore-demo", dependencies: ["ORE", "ORECursor"]),
    ],
    swiftLanguageVersions: [.v5]
)

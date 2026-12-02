// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OverlayRenderEngine",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ORE", targets: ["ORE"]),
        .executable(name: "ore-demo", targets: ["ore-demo"]),
    ],
    targets: [
        .target(name: "ORE", resources: [.copy("Resources/Fonts"), .copy("Resources/Sounds"), .copy("Resources/UI")]),
        .executableTarget(name: "ore-demo", dependencies: ["ORE"]),
    ],
    swiftLanguageVersions: [.v5]
)

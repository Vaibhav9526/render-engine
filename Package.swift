// swift-tools-version:5.9
import Foundation
import PackageDescription

let appInfo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Sources/ore/AppInfo.plist").path

// ORE v2: a clean start. One module per concern, dependencies point downwards only:
//   OREApp -> OREAgent, OREVoice, ORECursor, ORERender -> OREScene
let package = Package(
    name: "ORE",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ore", targets: ["ore"])],
    targets: [
        .target(name: "OREScene"),                                   // marks, beats, timeline, media clock. No UI, no Metal.
        .target(name: "ORERender", dependencies: ["OREScene"], resources: [.copy("Resources/Fonts")]),      // Metal: ink, paper cards, 3D stage, overlay window
        .target(name: "OREVoice", dependencies: ["OREScene"]),       // ElevenLabs streaming TTS and STT, word timing events
        .target(name: "ORECursor", dependencies: ["OREScene"]),      // guiding cursor: follow, flight, landing, bubble
        .target(name: "ORESpatial", dependencies: ["OREScene"]),     // spatial context: hold the keys and hover/circle something; trail, crop, element under the pointer
        .target(name: "OREAgent", dependencies: ["OREScene"]),       // model session (Codex app-server), beat stream parser, validator
        .target(name: "OREApp", dependencies: ["OREScene", "ORERender", "OREVoice", "ORECursor", "OREAgent"],
                resources: [.copy("Resources/Reference"), .copy("Resources/Sounds")]),
        .executableTarget(name: "ore", dependencies: ["OREApp", "OREScene", "OREVoice", "ORERender", "OREAgent", "ORESpatial", "ORECursor"], exclude: ["AppInfo.plist"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                                                         "-Xlinker", "__info_plist", "-Xlinker", appInfo])]),
    ]
)

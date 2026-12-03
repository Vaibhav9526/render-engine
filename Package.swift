// swift-tools-version:5.9
import PackageDescription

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
        .target(name: "OREApp", dependencies: ["ORERender", "OREVoice", "ORECursor", "OREAgent"]), // menu bar, notch, settings, permissions
        .executableTarget(name: "ore", dependencies: ["OREApp", "OREScene", "OREVoice", "ORERender", "OREAgent", "ORESpatial"]),
    ]
)

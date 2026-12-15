import Foundation

/// The question text and image attachments for one agent turn, with the spatial context folded in. Drop-in for the app
/// shell: pass `text` as the question and `attachments` next to the full-screen screenshot, and keep this value alive
/// until the turn ends (it owns the temporary crop file).
public struct SpatialTurnInput {
    public let text: String
    public let context: String?
    public let attachments: [URL]
    private let crop: CropFile?

    public init(spoken: String, spatial: SpatialQuestion?) {
        guard let spatial, !spatial.prompt.isEmpty, Self.usesSpatialContext(spoken, gesture: spatial.gesture) else {
            text = spoken
            context = nil
            attachments = []
            crop = nil
            return
        }
        context = spatial.prompt
        text = spoken + "\n\n[Screen context] " + spatial.prompt
        let file = spatial.makeCropFile()
        crop = file
        attachments = file.map { [$0.url] } ?? []
    }

    private static func usesSpatialContext(_ spoken: String, gesture: Gesture) -> Bool {
        // Holding push-to-talk with a stationary mouse is also classified as a hover.
        // A named sketch or a drawing follow-up shouldn't inherit that incidental location.
        guard case .hover = gesture else { return true }
        let text = spoken.lowercased()
        let words = text.split { !$0.isLetter && !$0.isNumber }
        let referring: Set<Substring> = ["this", "that", "these", "those", "here", "cursor", "pointer", "highlighted", "selected", "screen", "onscreen", "window", "hovering"]
        return words.contains { referring.contains($0) } || text.contains("pointing at")
    }
}

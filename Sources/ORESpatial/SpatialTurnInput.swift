import Foundation

/// The question text and image attachments for one agent turn, with the spatial context folded in. Drop-in for the app
/// shell: pass `text` as the question and `attachments` next to the full-screen screenshot, and keep this value alive
/// until the turn ends (it owns the temporary crop file).
public struct SpatialTurnInput {
    public let text: String
    public let attachments: [URL]
    private let crop: CropFile?

    public init(spoken: String, spatial: SpatialQuestion?) {
        guard let spatial, !spatial.prompt.isEmpty else { text = spoken; attachments = []; crop = nil; return }
        text = spoken + "\n\n[Screen context] " + spatial.prompt
        let file = spatial.makeCropFile()
        crop = file
        attachments = file.map { [$0.url] } ?? []
    }
}

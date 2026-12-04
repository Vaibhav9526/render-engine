import Foundation
import OREVoice

/// A short spoken acknowledgement ("Good question!") played the moment a question is transcribed, so the person hears the
/// assistant respond while the model takes its few seconds to start. Phrases are synthesized once with the chosen voice
/// and cached on disk; playing one costs nothing. It is cut off as soon as the real answer starts.
@MainActor
final class FillerVoice {
    private final class Events: VoiceEvents {
        func lineStarted(_ index: Int, at: Double) {}
        func wordReached(line: Int, word: Int, at: Double) {}
        func lineFinished(_ index: Int, at: Double) {}
    }

    static let phrases = ["Good question!", "Mm, let me think.", "Okay, one second.", "Let's see.", "Ooh, nice one."]

    private var clips: [Int: [Int16]] = [:]
    private var player: GaplessPlayer?
    private let events = Events()
    private var next = 0
    private var preparing = false
    private var preparedKey = ""

    private static func folder(for config: ElevenLabsConfig) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("ORE/fillers-\(config.voiceID)-\(config.modelID)", isDirectory: true)
    }

    /// Loads the cached phrases for this voice, synthesizing any that are missing. Safe to call repeatedly.
    func prepare(config: ElevenLabsConfig) {
        let key = "\(config.voiceID)/\(config.modelID)"
        guard !preparing, key != preparedKey else { return }
        preparing = true
        let folder = Self.folder(for: config)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Task { @MainActor [weak self] in
            var loaded: [Int: [Int16]] = [:]
            for (index, text) in Self.phrases.enumerated() {
                let file = folder.appendingPathComponent("\(index).pcm")
                if let data = try? Data(contentsOf: file), data.count > 2_000 {
                    loaded[index] = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
                } else if let audio = try? await ElevenLabsClient.synthesize(text, config: config), !audio.pcm.isEmpty {
                    loaded[index] = audio.pcm
                    try? audio.pcm.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: file)
                }
            }
            self?.clips = loaded
            self?.preparedKey = key
            self?.preparing = false
        }
    }

    var isReady: Bool { !clips.isEmpty }

    func play() {
        guard !clips.isEmpty else { return }
        let keys = clips.keys.sorted()
        let index = keys[next % keys.count]
        next += 1
        stop()
        let player = GaplessPlayer(events: events)
        self.player = player
        try? player.enqueue(index: 0, pcm: clips[index] ?? [], wordOffsets: [])
    }

    func stop() {
        player?.stop()
        player = nil
    }
}

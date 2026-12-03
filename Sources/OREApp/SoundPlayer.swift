import AVFoundation
import Foundation

public enum SoundCue: String, CaseIterable {
    case listenStart = "listen_start"
    case listenEnd = "listen_stop"
    case done
    case error
    case pen = "pen_scratch"
    case whoosh = "cursor_whoosh"
    case card = "card_appear"
    case pop = "build_pop"
    case notchOpen = "notch_open"
}

/// UI and renderer callers supply the cue at the event that should make it audible.
@MainActor
public final class SoundPlayer {
    private let resourceURL: (SoundCue) -> URL?
    private var players: [SoundCue: AVAudioPlayer] = [:]
    private var unavailable: Set<SoundCue> = []

    public init(resourceURL: ((SoundCue) -> URL?)? = nil) {
        self.resourceURL = resourceURL ?? {
            Bundle.module.url(forResource: $0.rawValue, withExtension: "mp3", subdirectory: "Sounds")
        }
    }

    public func play(_ cue: SoundCue) {
        guard let sound = player(for: cue) else { return }
        sound.currentTime = 0
        sound.play()
    }

    public func duration(of cue: SoundCue) -> TimeInterval? {
        player(for: cue)?.duration
    }

    private func player(for cue: SoundCue) -> AVAudioPlayer? {
        if let sound = players[cue] { return sound }
        guard !unavailable.contains(cue) else { return nil }
        guard let url = resourceURL(cue), let sound = try? AVAudioPlayer(contentsOf: url) else {
            unavailable.insert(cue)
            return nil
        }
        sound.volume = cue == .pen ? 0.32 : 0.56
        players[cue] = sound
        return sound
    }
}

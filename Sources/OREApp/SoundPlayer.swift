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
    /// Writing on paper (loops while a 2D stroke is being drawn), a marker on a blackboard (loops while the 3D model is
    /// sketched in), an eraser rubbing the board (clearing the old drawing for a new question), a sticky note peeled off (Escape).
    case penPaperLoop = "pen_paper_loop"
    case markerBoardLoop = "marker_board_loop"
    case boardRub = "board_rub"
    case stickyPeel = "sticky_peel"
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

    private var loopCue: SoundCue?

    /// Starts the given looping cue with a short fade in (and fades out whichever loop was playing); nil stops the loop.
    public func setLoop(_ cue: SoundCue?) {
        guard cue != loopCue else { return }
        if let old = loopCue, let sound = players[old] {
            sound.setVolume(0, fadeDuration: 0.12)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak sound] in if sound?.volume == 0 { sound?.pause() } }
        }
        loopCue = cue
        guard let cue, let sound = player(for: cue) else { return }
        sound.numberOfLoops = -1
        sound.volume = 0
        sound.play()
        sound.setVolume(0.5, fadeDuration: 0.1)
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

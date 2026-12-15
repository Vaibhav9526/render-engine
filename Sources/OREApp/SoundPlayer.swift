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
    /// General effects for what a model does: a block sliding on a hard or a smooth surface, a heavy load set down, a wooden
    /// knock (a latch or pivot), a light metal tap, a water drop, and three loops (gears ticking, air from a fan, a motor hum).
    case slideHard = "slide_hard"
    case slideSmooth = "slide_smooth"
    case thudHeavy = "thud_heavy"
    case clackWood = "clack_wood"
    case metalClink = "metal_clink"
    case waterDrip = "water_drip"
    case gearTickLoop = "gear_tick_loop"
    case airWhooshLoop = "air_whoosh_loop"
    case motorHumLoop = "motor_hum_loop"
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
                ?? Bundle.module.url(forResource: $0.rawValue, withExtension: "m4a", subdirectory: "Sounds")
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

    // MARK: General effects (SoundDirector)

    /// Segments (loops and slides) playing now, by the director's id; at most `maxEffectLoops`, next to the single pen/marker loop above.
    public static let maxEffectLoops = 2
    private var effectLoops: [String: SoundCue] = [:]

    /// A one-shot at its own level (not the cue's default volume).
    public func play(_ cue: SoundCue, gain: Double) {
        guard let sound = player(for: cue), !effectLoops.values.contains(cue) else { return }
        sound.numberOfLoops = 0
        sound.volume = Float(min(max(gain, 0), 1))
        sound.currentTime = 0
        sound.play()
    }

    /// Starts a looping cue under `id`. Returns false (and plays nothing) when two effect loops already play or the cue is in use.
    @discardableResult
    public func startEffectLoop(_ id: String, cue: SoundCue, gain: Double) -> Bool {
        guard effectLoops[id] == nil, effectLoops.count < Self.maxEffectLoops, !effectLoops.values.contains(cue),
              let sound = player(for: cue) else { return false }
        effectLoops[id] = cue
        sound.numberOfLoops = -1
        sound.volume = 0
        sound.currentTime = 0
        sound.play()
        sound.setVolume(Float(min(max(gain, 0), 1)), fadeDuration: 0.12)
        return true
    }

    public func setEffectLoopGain(_ id: String, _ gain: Double) {
        guard let cue = effectLoops[id], let sound = players[cue] else { return }
        sound.setVolume(Float(min(max(gain, 0), 1)), fadeDuration: 0.08)
    }

    /// Fades the loop out and stops it.
    public func stopEffectLoop(_ id: String, fade: Double = 0.15) {
        guard let cue = effectLoops.removeValue(forKey: id), let sound = players[cue] else { return }
        sound.setVolume(0, fadeDuration: fade)
        DispatchQueue.main.asyncAfter(deadline: .now() + fade + 0.03) { [weak self, weak sound] in
            // A new loop of the same cue may have started in the meantime.
            if let self, !self.effectLoops.values.contains(cue) { sound?.pause() }
        }
    }

    public var effectLoopCount: Int { effectLoops.count }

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
        sound.volume = [.pen, .whoosh, .notchOpen].contains(cue) ? 0.32 : 0.56
        players[cue] = sound
        return sound
    }
}

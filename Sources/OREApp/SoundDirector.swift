import Foundation
import OREScene

/// Where the director sends sounds. `SoundPlayer` is the real one; tests use a recorder.
@MainActor
public protocol SfxOutput: AnyObject {
    func effect(_ cue: SfxCue, gain: Double)
    /// Returns false when the sound could not start (two loops already play).
    func startSegment(_ id: String, cue: SfxCue, gain: Double) -> Bool
    func setSegmentGain(_ id: String, _ gain: Double)
    func stopSegment(_ id: String)
}

extension SoundPlayer: SfxOutput {
    public func effect(_ cue: SfxCue, gain: Double) {
        if let c = SoundCue(rawValue: cue.rawValue) { play(c, gain: gain) }
    }
    public func startSegment(_ id: String, cue: SfxCue, gain: Double) -> Bool {
        SoundCue(rawValue: cue.rawValue).map { startEffectLoop(id, cue: $0, gain: gain) } ?? false
    }
    public func setSegmentGain(_ id: String, _ gain: Double) { setEffectLoopGain(id, gain) }
    public func stopSegment(_ id: String) { stopEffectLoop(id) }
}

/// Plays a `SoundScore` against the live scene clock. Call `tick` with the audio-driven clock on every frame; it does a handful
/// of comparisons unless something starts or stops. Never fights the narration: levels come from the score's ducking.
@MainActor
public final class SoundDirector {
    private let output: SfxOutput
    private let enabled: () -> Bool
    public private(set) var score = SoundScore()
    private var lastTime: Double?
    private var playing: [String: Double] = [:]   // segment id -> last level sent
    /// A one-shot older than this when its turn comes (a stalled clock) is skipped, not played late.
    public static let staleAfter = 0.3

    public init(output: SfxOutput, enabled: @escaping () -> Bool = { true }) {
        self.output = output
        self.enabled = enabled
    }

    /// A new plan (the scene was rebuilt as sentences arrived). Segments still in the plan keep playing; one-shots already passed stay passed.
    public func setScore(_ new: SoundScore) {
        score = new
        let ids = Set(new.segments.map(\.id))
        for id in playing.keys where !ids.contains(id) { output.stopSegment(id); playing[id] = nil }
    }

    public func tick(_ time: Double) {
        guard enabled() else { stopAll(); lastTime = time; return }
        defer { lastTime = time }
        guard !score.isEmpty else { return }
        let previous = lastTime ?? time
        if time >= previous {
            for shot in score.oneShots where shot.time > previous && shot.time <= time && time - shot.time <= Self.staleAfter {
                output.effect(shot.cue, gain: score.level(shot.gain, at: shot.time))
            }
        }
        for seg in score.segments {
            let on = seg.start <= time && time < seg.end
            if on {
                let level = score.level(seg.gain, at: time)
                if let sent = playing[seg.id] {
                    if abs(sent - level) > 0.015 { output.setSegmentGain(seg.id, level); playing[seg.id] = level }
                } else if output.startSegment(seg.id, cue: seg.cue, gain: level) {
                    playing[seg.id] = level
                }
            } else if playing[seg.id] != nil {
                output.stopSegment(seg.id)
                playing[seg.id] = nil
            }
        }
    }

    /// Dismiss, Escape, a new question or muted settings: everything goes quiet at once.
    public func stopAll() {
        for id in playing.keys { output.stopSegment(id) }
        playing.removeAll()
    }

    /// A new drawing: forget the old plan and clock.
    public func reset() {
        stopAll()
        score = SoundScore()
        lastTime = nil
    }
}

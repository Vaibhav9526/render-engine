import Foundation

/// Plays a scene: speaks each beat in order and feeds the real audio events into the timeline,
/// so strokes are always scheduled against what the listener is hearing.
public final class Director: SpeechEvents {
    public let timeline: Timeline
    public let clock: MediaClock
    private let speech: SpeechProvider
    private var beat = -1
    public var beatGap = 0.35
    public private(set) var finished = false
    public var onFinish: (() -> Void)?

    public init(timeline: Timeline, clock: MediaClock, speech: SpeechProvider) {
        self.timeline = timeline
        self.clock = clock
        self.speech = speech
    }

    public func start() {
        beat = -1
        finished = false
        advance()
    }

    public func stop() { speech.stop() }

    private func advance() {
        beat += 1
        guard beat < timeline.scene.beats.count else {
            finished = true
            onFinish?()
            return
        }
        speech.speak(timeline.scene.beats[beat].say, events: self)
    }

    public func speechStarted(at t: Double) {
        timeline.beginBeat(beat, at: t)
        // Fetch the next phrase's audio while this one plays so there is no gap between beats.
        if beat + 1 < timeline.scene.beats.count { speech.prefetch(timeline.scene.beats[beat + 1].say) }
    }

    public func speechReachedWord(_ index: Int, at t: Double) { timeline.wordSpoken(beat: beat, index: index, at: t) }

    public func speechFinished(at t: Double) {
        timeline.endBeat(beat, at: t)
        DispatchQueue.main.asyncAfter(deadline: .now() + beatGap) { [weak self] in self?.advance() }
    }
}

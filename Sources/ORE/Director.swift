import Foundation

/// Plays a scene: speaks each beat in order and feeds the real audio events into the timeline,
/// so strokes are always scheduled against what the listener is hearing.
/// Beats may keep arriving while it plays (`appendBeat`); it waits for the next one if it runs dry.
public final class Director: SpeechEvents {
    public let timeline: Timeline
    public let clock: MediaClock
    private let speech: SpeechProvider
    private var beat = -1
    private var waiting = false
    private var begun = Set<Int>()
    /// Bumped by start() and stop(): closures scheduled before either must not act afterwards.
    private var epoch = 0
    /// Called when the director has to work around a problem (for example audio that never started).
    public var onNotice: ((String) -> Void)?
    /// Seconds to wait for a phrase's audio to start before drawing without it.
    public var audioStartTimeout = 8.0
    private var streamOpen = false
    public var beatGap = 0.35
    public private(set) var finished = false
    public var onFinish: (() -> Void)?
    /// Caption feed: the sentence being spoken and the index of the word being said (-1 before the first word).
    public var onCaption: ((String, Int) -> Void)?
    /// Called after a beat is appended so the renderer can build GPU data for it.
    public var onBeatAppended: (() -> Void)?

    public init(timeline: Timeline, clock: MediaClock, speech: SpeechProvider, streaming: Bool = false) {
        self.timeline = timeline
        self.clock = clock
        self.speech = speech
        self.streamOpen = streaming
    }

    public func start() {
        epoch += 1
        beat = -1
        finished = false
        begun = []
        advance()
    }

    public func stop() {
        epoch += 1
        streamOpen = false
        waiting = false
        speech.stop()
    }

    /// A new beat arrived from the model. Compile it into the timeline and speak it when its turn comes.
    public func appendBeat(_ b: Beat, naturals: [Double], advances: [Double]? = nil, centers: [Point?]) {
        timeline.appendBeat(b, naturals: naturals, advances: advances, centers: centers)
        speech.prefetch(b.say)   // start fetching audio for every beat as soon as it exists, not one beat ahead
        onBeatAppended?()
        if waiting {
            waiting = false
            advance()
        }
    }

    /// The model has finished writing; nothing more will be appended.
    public func endStream() {
        streamOpen = false
        if waiting {
            waiting = false
            advance()
        }
    }

    private func advance() {
        let next = beat + 1
        guard next < timeline.scene.beats.count else {
            if streamOpen { waiting = true; return }
            finished = true
            timeline.flushPending(at: clock.now())   // never leave a mark undrawn
            onFinish?()
            return
        }
        beat = next
        let mine = next
        let myEpoch = epoch
        speech.speak(timeline.scene.beats[beat].say, events: self)
        // If the audio never starts (lost event, hung request) draw anyway at an estimated pace instead of stalling.
        DispatchQueue.main.asyncAfter(deadline: .now() + audioStartTimeout) { [weak self] in
            guard let self, self.epoch == myEpoch, self.beat == mine, !self.begun.contains(mine), !self.finished else { return }
            self.onNotice?("The voice did not start; drawing without it.")
            self.speech.stop()
            self.speechStarted(at: self.clock.now())
            let estimate = self.timeline.estimatedDuration(ofBeat: mine)
            DispatchQueue.main.asyncAfter(deadline: .now() + estimate) { [weak self] in
                guard let self, self.epoch == myEpoch, self.beat == mine, !self.finished else { return }
                self.speechFinished(at: self.clock.now())
            }
        }
    }

    public func speechStarted(at t: Double) {
        guard begun.insert(beat).inserted else { return }
        timeline.beginBeat(beat, at: t)
        onCaption?(timeline.scene.beats[beat].say, -1)
        // Fetch the next phrase's audio while this one plays so there is no gap between beats.
        if beat + 1 < timeline.scene.beats.count { speech.prefetch(timeline.scene.beats[beat + 1].say) }
    }

    public func speechReachedWord(_ index: Int, at t: Double) {
        timeline.wordSpoken(beat: beat, index: index, at: t)
        onCaption?(timeline.scene.beats[beat].say, index)
    }

    public func speechFinished(at t: Double) {
        timeline.endBeat(beat, at: t)
        let myEpoch = epoch
        DispatchQueue.main.asyncAfter(deadline: .now() + beatGap) { [weak self] in
            guard let self, self.epoch == myEpoch else { return }
            self.advance()
        }
    }
}

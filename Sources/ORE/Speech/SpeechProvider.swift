import Foundation
import AVFoundation
import QuartzCore

/// What a voice reports while it plays one phrase. Times are on the shared `MediaClock`.
public protocol SpeechEvents: AnyObject {
    func speechStarted(at t: Double)
    func speechReachedWord(_ index: Int, at t: Double)
    func speechFinished(at t: Double)
}

/// Any TTS source can drive the engine by implementing this. Put real audio-start time into `speechStarted`.
/// For a server TTS (OpenAI, Gemini, ElevenLabs) report `speechStarted` from the player's actual first-buffer
/// time, and `speechReachedWord` from the provider's word timestamps if it has them.
public protocol SpeechProvider: AnyObject {
    func speak(_ text: String, events: SpeechEvents)
    func stop()
    /// Optional: start preparing audio for a phrase that will be spoken soon (network TTS).
    func prefetch(_ text: String)
}

public extension SpeechProvider {
    func prefetch(_ text: String) {}
}

/// Local macOS voice. Uses the synthesizer's per-word callbacks, so alignment is word-level and free.
public final class SystemSpeech: NSObject, SpeechProvider, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private weak var events: SpeechEvents?
    private var wordStarts: [Int] = []
    private let clock: MediaClock
    public var rate: Float = AVSpeechUtteranceDefaultSpeechRate
    public var voiceIdentifier: String?
    /// Positive values shift reported times later, to cover output latency.
    public var latency: Double = 0

    public init(clock: MediaClock) {
        self.clock = clock
        super.init()
        synth.delegate = self
    }

    public func speak(_ text: String, events: SpeechEvents) {
        self.events = events
        wordStarts = []
        var inWord = false
        for (i, ch) in text.enumerated() {
            if ch.isWhitespace { inWord = false } else if !inWord { wordStarts.append(i); inWord = true }
        }
        let u = AVSpeechUtterance(string: text)
        u.rate = rate
        if let id = voiceIdentifier { u.voice = AVSpeechSynthesisVoice(identifier: id) }
        synth.speak(u)
    }

    public func stop() { synth.stopSpeaking(at: .immediate) }

    public func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        events?.speechStarted(at: clock.now() + latency)
    }

    public func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString r: NSRange, utterance u: AVSpeechUtterance) {
        let index = max(wordStarts.lastIndex(where: { $0 <= r.location }) ?? 0, 0)
        events?.speechReachedWord(index, at: clock.now() + latency)
    }

    public func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        events?.speechFinished(at: clock.now() + latency)
    }
}

/// No audio: pretends to speak at a fixed pace. Lets the engine run headless and in tests.
public final class SilentSpeech: SpeechProvider {
    public var wordsPerSecond = 2.6
    private let clock: MediaClock
    private var generation = 0

    public init(clock: MediaClock) { self.clock = clock }

    public func speak(_ text: String, events: SpeechEvents) {
        generation += 1
        let mine = generation
        let words = text.split(whereSeparator: { $0.isWhitespace }).count
        events.speechStarted(at: clock.now())
        for w in 0..<words {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(w) / wordsPerSecond) { [weak self, weak events] in
                guard let self, self.generation == mine else { return }
                events?.speechReachedWord(w, at: self.clock.now())
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(words) / wordsPerSecond) { [weak self, weak events] in
            guard let self, self.generation == mine else { return }
            events?.speechFinished(at: self.clock.now())
        }
    }

    public func stop() { generation += 1 }
}

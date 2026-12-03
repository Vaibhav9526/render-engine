import Foundation
import OREAgent
import OREVoice

/// Connects incremental narration to the voice player. All playback positions come from VoiceEvents.
final class ReplyPlayback: VoiceEvents {
    let sentences = SayQueue()
    var onCaption: ((String, Int?) -> Void)?
    var onFinish: (() -> Void)?
    var onFailure: ((Error) -> Void)?

    private let config: ElevenLabsConfig
    private lazy var player = GaplessPlayer(events: self)
    private var requests: [Int: Task<Void, Never>] = [:]
    private var waiting: [Int] = []
    private var ready: [Int: SynthesisResult] = [:]
    private var spoken: [Int: String] = [:]
    private var playing: Set<Int> = []
    private var streamEnded = false
    private var stopped = false

    init(config: ElevenLabsConfig) {
        self.config = config
        sentences.onSay = { [weak self] id, text in self?.synthesize(id: id, text: text) }
    }

    private func synthesize(id: Int, text: String) {
        guard !stopped else { return }
        waiting.append(id)
        requests[id] = Task { @MainActor [weak self, config] in
            do {
                let audio = try await ElevenLabsClient.synthesize(text, config: config)
                try Task.checkCancellation()
                self?.received(audio, id: id)
            } catch is CancellationError {
                return
            } catch {
                self?.fail(error)
            }
        }
    }

    @MainActor
    private func received(_ audio: SynthesisResult, id: Int) {
        guard !stopped else { return }
        requests[id] = nil
        ready[id] = audio
        while let first = waiting.first, let next = ready.removeValue(forKey: first) {
            waiting.removeFirst()
            guard !next.pcm.isEmpty else { continue }
            spoken[first] = next.line.text
            playing.insert(first)
            do {
                try player.enqueue(index: first, pcm: next.pcm, wordOffsets: next.line.wordOffsets)
            } catch {
                fail(error)
                return
            }
        }
        finishIfReady()
    }

    func finishStream() {
        streamEnded = true
        finishIfReady()
    }

    func fail(_ error: Error) {
        guard !stopped else { return }
        stop()
        onFailure?(error)
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        for request in requests.values { request.cancel() }
        requests.removeAll()
        ready.removeAll()
        waiting.removeAll()
        if !playing.isEmpty { player.stop() }
        playing.removeAll()
        spoken.removeAll()
    }

    private func finishIfReady() {
        guard streamEnded, !stopped, waiting.isEmpty, playing.isEmpty else { return }
        stop()
        onFinish?()
    }

    func lineStarted(_ index: Int, at: Double) {
        if !stopped, let text = spoken[index] { onCaption?(text, nil) }
    }

    func wordReached(line: Int, word: Int, at: Double) {
        if !stopped, let text = spoken[line] { onCaption?(text, word) }
    }

    func lineFinished(_ index: Int, at: Double) {
        spoken[index] = nil
        playing.remove(index)
        finishIfReady()
    }
}

import Foundation
import OREAgent
import OREVoice

/// Connects incremental narration to the voice player. All playback positions come from VoiceEvents.
final class ReplyPlayback: VoiceEvents {
    // Synthesize while marks stream, but start the audio gate only once that beat has closed.
    let sentences = SayQueue()
    private var closedBeats: Set<Int> = []
    private var ready: [Int: SynthesisResult] = [:]
    var onCaption: ((String, Int?) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onFinish: (() -> Void)?
    var onFailure: ((Error) -> Void)?
    /// A sentence's first audible sample (device latency included), on CACurrentMediaTime.
    var onLineStarted: ((Int, Double) -> Void)?
    /// A sentence's real length in seconds, known once its audio has fully arrived.
    var onLineDuration: ((Int, Double) -> Void)?

    var onPlayback: ((Int, Double, Bool) -> Void)?
    var onLineSkipped: ((Int) -> Void)?

    private let config: ElevenLabsConfig
    private lazy var player: GaplessPlayer = {
        let player = GaplessPlayer(events: self)
        player.onProgress = { [weak self] index, position, _ in
            guard let self, !self.stopped, let beat = self.lines.beat(forAudio: index) else { return }
            self.onPlayback?(beat, position, false)
        }
        player.onLevel = { [weak self] level in self?.onLevel?(level) }
        player.onError = { [weak self] error in self?.fail(error) }
        return player
    }()
    private var requests: [Int: Task<Void, Never>] = [:]
    private var spoken: [Int: String] = [:]
    private var playing: Set<Int> = []
    private var streamEnded = false
    private var lastFailure: Error?
    private var anySpeech = false
    private var stopped = false
    /// Beats without narration have no audio, so beat ids skip numbers. The player needs consecutive indices (a gap would
    /// stall everything after it), so each spoken sentence gets the next audio index and these maps translate back.
    private var lines = DenseLineIndex()

    init(config: ElevenLabsConfig) {
        self.config = config
        sentences.onBeat = { [weak self] id, _ in
            self?.closedBeats.insert(id)
            MainActor.assumeIsolated { self?.enqueueIfReady(id) }
        }
        sentences.onSay = { [weak self] id, text in self?.synthesize(id: id, text: text) }
    }

    /// Picture first: each sentence waits until `drawingVisible(beat:)` says its drawing has landed (at most
    /// `GaplessPlayer.gateTimeout` seconds).
    func holdForDrawing() { player.gated = true }
    private var visibleBeats: Set<Int> = []

    /// The drawing of this beat is on screen (or it has nothing to draw): its sentence may play.
    func drawingVisible(beat: Int) {
        visibleBeats.insert(beat)
        if let index = lines.audio(forBeat: beat) { player.release(index) }
    }

    private func synthesize(id: Int, text: String) {
        guard !stopped else { return }
        let audioIndex = lines.assign(beat: id)
        if visibleBeats.contains(id) { player.release(audioIndex) }
        playing.insert(audioIndex)
        spoken[audioIndex] = text
        player.beginLine(audioIndex)
        // Two synthesis lanes keep the next sentence ready without bursting an entire answer at the API.
        let previous = lines.beat(forAudio: audioIndex - 2).flatMap { requests[$0] }
        requests[id] = Task { @MainActor [weak self, config] in
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                // Commit a complete sentence atomically so a network stall cannot split a spoken word.
                let audio = try await ElevenLabsClient.synthesize(text, config: config)
                try Task.checkCancellation()
                guard let self, !self.stopped else { return }
                self.requests[id] = nil
                self.ready[id] = audio
                self.enqueueIfReady(id)
            } catch {
                if !Task.isCancelled { self?.lineFailed(id: id, error: error) }
            }
        }
    }

    @MainActor
    private func enqueueIfReady(_ id: Int) {
        guard !stopped, closedBeats.contains(id), let index = lines.audio(forBeat: id),
              let audio = ready.removeValue(forKey: id) else { return }
        do {
            try player.enqueue(index: index, pcm: audio.pcm, wordOffsets: audio.line.wordOffsets)
            onLineDuration?(id, audio.line.duration)
            FileHandle.standardError.write(Data(String(format: "voice: line %d synthesized %.2fs (%d words)\n",
                index, audio.line.duration, audio.line.text.split(whereSeparator: \.isWhitespace).count).utf8))
        } catch {
            lineFailed(id: id, error: error)
        }
    }

    /// One sentence failing must not silence the rest: close it empty and carry on. Only a reply with no audio at all fails.
    @MainActor
    private func lineFailed(id: Int, error: Error) {
        guard !stopped else { return }
        requests[id] = nil
        lastFailure = error
        onLineSkipped?(id)
        player.endLine(lines.audio(forBeat: id) ?? id)
    }

    func finishStream() {
        sentences.flush()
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
        if !playing.isEmpty { player.stop() }
        playing.removeAll()
        spoken.removeAll()
    }

    private func finishIfReady() {
        guard streamEnded, !stopped, playing.isEmpty else { return }
        if !anySpeech, let lastFailure { fail(lastFailure); return }
        stop()
        onFinish?()
    }

    func lineStarted(_ index: Int, at: Double) {
        FileHandle.standardError.write(Data(String(format: "voice: line %d started %.2f\n", index, at).utf8))
        anySpeech = true
        if !stopped { onLineStarted?(lines.beat(forAudio: index) ?? index, at) }
        if !stopped, let text = spoken[index] { onCaption?(text, nil) }
    }

    func wordReached(line: Int, word: Int, at: Double) {
        if !stopped, let text = spoken[line] { onCaption?(text, word) }
    }

    func lineFinished(_ index: Int, at: Double) {
        FileHandle.standardError.write(Data(String(format: "voice: line %d finished %.2f\n", index, at).utf8))
        if !stopped, let beat = lines.beat(forAudio: index) { onPlayback?(beat, 0, true) }
        spoken[index] = nil
        playing.remove(index)
        finishIfReady()
    }
}

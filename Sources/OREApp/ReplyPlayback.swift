import Foundation
import OREAgent
import OREVoice

/// Connects incremental narration to the voice player. All playback positions come from VoiceEvents.
final class ReplyPlayback: VoiceEvents {
    let sentences: SayQueue = { let queue = SayQueue(); queue.syncSpeechWithMarks = true; return queue }()
    var onCaption: ((String, Int?) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onFinish: (() -> Void)?
    var onFailure: ((Error) -> Void)?
    /// A sentence's first audible sample (device latency included), on CACurrentMediaTime.
    var onLineStarted: ((Int, Double) -> Void)?
    /// A sentence's real length in seconds, known once its audio has fully arrived.
    var onLineDuration: ((Int, Double) -> Void)?

    private let config: ElevenLabsConfig
    private lazy var player: GaplessPlayer = {
        let player = GaplessPlayer(events: self)
        player.onLevel = { [weak self] level in self?.onLevel?(level) }
        player.onError = { [weak self] error in self?.fail(error) }
        return player
    }()
    private var requests: [Int: Task<Void, Never>] = [:]
    private var spoken: [Int: String] = [:]
    private var playing: Set<Int> = []
    private var streamEnded = false
    private var failures = 0
    private var anySpeech = false
    private var stopped = false
    /// Beats without narration have no audio, so beat ids skip numbers. The player needs consecutive indices (a gap would
    /// stall everything after it), so each spoken sentence gets the next audio index and these maps translate back.
    private var lines = DenseLineIndex()

    init(config: ElevenLabsConfig) {
        self.config = config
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
        requests[id] = Task { @MainActor [weak self, config] in
            do {
                // Audio is fed to the player chunk by chunk, so sound starts on the first chunk, not after the whole sentence.
                let audio = try await ElevenLabsClient.synthesize(text, config: config, onChunk: { pcm, words in
                    DispatchQueue.main.async { self?.chunk(id: id, pcm: pcm, words: words) }
                })
                try Task.checkCancellation()
                self?.completed(audio, id: id)
            } catch is CancellationError {
                return
            } catch {
                self?.lineFailed(id: id, error: error)
            }
        }
    }

    @MainActor
    private func chunk(id: Int, pcm: [Int16], words: [Double]) {
        guard !stopped else { return }
        do {
            let index = lines.audio(forBeat: id) ?? id
            try player.append(index, pcm: pcm)
            player.setWords(index, offsets: words)
        } catch {
            lineFailed(id: id, error: error)
        }
    }

    @MainActor
    private func completed(_ audio: SynthesisResult, id: Int) {
        guard !stopped else { return }
        requests[id] = nil
        let index = lines.audio(forBeat: id) ?? id
        player.setWords(index, offsets: audio.line.wordOffsets)
        player.endLine(index)
        FileHandle.standardError.write(Data(String(format: "voice: line %d synthesized %.2fs at %.2f: %@\n", index, audio.line.duration, ProcessInfo.processInfo.systemUptime, String(audio.line.text.prefix(50))).utf8))
        onLineDuration?(id, audio.line.duration)
        finishIfReady()
    }

    /// One sentence failing must not silence the rest: close it empty and carry on. Only a reply with no audio at all fails.
    @MainActor
    private func lineFailed(id: Int, error: Error) {
        guard !stopped else { return }
        requests[id] = nil
        failures += 1
        player.endLine(lines.audio(forBeat: id) ?? id)
        if !anySpeech && failures >= 1 && playing.count <= 1 { fail(error) }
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
        if !playing.isEmpty { player.stop() }
        playing.removeAll()
        spoken.removeAll()
    }

    private func finishIfReady() {
        guard streamEnded, !stopped, playing.isEmpty else { return }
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
        spoken[index] = nil
        playing.remove(index)
        finishIfReady()
    }
}

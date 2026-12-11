import Foundation
import AVFoundation
import QuartzCore

public protocol VoiceEvents: AnyObject {
    /// The first audible sample of the sentence (device latency included). `at` is on `CACurrentMediaTime`.
    func lineStarted(_ index: Int, at: Double)
    func wordReached(line: Int, word: Int, at: Double)
    func lineFinished(_ index: Int, at: Double)
}

/// Plays sentences back to back on ONE audio node, so the next sentence follows the previous with no gap. Audio can arrive
/// in chunks while the sentence is still being synthesized, so sound starts at the first chunk. Chunks of a later sentence
/// that arrive early are held until the earlier sentence has ended. Events follow what the output reports as played back,
/// not timers: a stalled stream stops progress. If the output device changes (headphones, Bluetooth) the engine is rebuilt
/// and the unplayed audio is scheduled again. Call from the main queue.
public final class GaplessPlayer {
    private struct Line {
        var index: Int
        var wordOffsets: [Double] = []
        var buffersLeft = 0
        var completedFrames = 0
        var nextWord = 0
        var started = false
        var ended = false
        var finished = false
    }
    private struct Pending { var line: Int; var buffer: AVAudioPCMBuffer }

    public static let sampleRate = TTSChunkParser.sampleRate
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: TTSChunkParser.sampleRate, channels: 1, interleaved: false)!
    private weak var events: VoiceEvents?
    private var lines: [Int: Line] = [:]
    private var fifo: [Pending] = []            // scheduled, not yet played back, in order
    private var held: [Int: [AVAudioPCMBuffer]] = [:]
    private var scheduling = 0                  // the sentence whose audio may be scheduled now
    private var headStart: Double?
    private var timer: Timer?
    private var configObserver: NSObjectProtocol?
    private var running = false
    private var generation = 0                  // bumps on rebuild so stale completions are ignored
    private var lastLevel: Float?
    private var lastPlayedAt: Double?            // when a buffer last finished playing (or the queue last started)
    private var stallRestarts = 0                // watchdog restarts since audio last made progress
    /// Picture first, then voice: when gated, a sentence plays only once `release(_:)` names it (the app does that when its drawing
    /// has landed). A sentence held for more than `gateTimeout` seconds plays anyway, so the voice can never hang.
    public var gated = false
    public static let gateTimeout = 2.0
    private var released: Set<Int> = []
    private var heldSince: Double?
    public var muted = false
    /// Called when the output device changed and the engine was rebuilt.
    public var onRebuild: (() -> Void)?
    /// The engine could not restart after a device change (audio stops); the caller should tell the person.
    public var onError: ((Error) -> Void)?
    /// Voice amplitude around the current position on the playback clock. Zero when the queue is idle.
    public var onLevel: ((Float) -> Void)?
    /// Elapsed audio in the current line, excluding any time spent waiting for the next buffer.
    var onProgress: ((_ position: Double, _ at: Double) -> Void)?

    public init(events: VoiceEvents) {
        self.events = events
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    deinit { stop() }

    // MARK: Queueing

    public func beginLine(_ index: Int) {
        if lines[index] == nil { lines[index] = Line(index: index) }
    }

    /// Add audio for a sentence (16-bit 24 kHz mono). May be called many times per sentence.
    public func append(_ index: Int, pcm: [Int16]) throws {
        guard !pcm.isEmpty else { return }
        beginLine(index)
        try startIfNeeded()   // the clock runs from the first audio, so a held sentence's safety release can fire
        let buffers = Self.buffers(from: pcm, format: format)
        lines[index]!.buffersLeft += buffers.count
        if index == scheduling && (!gated || released.contains(index)) { try schedule(buffers, line: index) } else {
            held[index, default: []] += buffers
        }
    }

    /// Word start times, in seconds from the start of the sentence. May grow as the stream delivers alignment.
    public func setWords(_ index: Int, offsets: [Double]) {
        lines[index]?.wordOffsets = offsets
    }

    /// No more audio will come for this sentence.
    public func endLine(_ index: Int) {
        beginLine(index)
        lines[index]!.ended = true
        advanceIfDone()
    }

    /// The drawing for sentence `index` is on screen: its voice may play.
    public func release(_ index: Int) {
        released.insert(index)
        guard index == scheduling, let buffers = held.removeValue(forKey: index) else { return }
        heldSince = nil
        try? schedule(buffers, line: index)
        advanceIfDone()
    }

    public func enqueue(index: Int, pcm: [Int16], wordOffsets: [Double]) throws {
        beginLine(index)
        try append(index, pcm: pcm)
        setWords(index, offsets: wordOffsets)
        endLine(index)
    }

    public func stop() {
        timer?.invalidate(); timer = nil
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        generation += 1
        node.stop(); engine.stop()
        running = false; fifo.removeAll(); held.removeAll(); lines.removeAll(); headStart = nil; scheduling = 0
        released.removeAll(); heldSince = nil
        emitLevel(0)
    }

    // MARK: Engine

    private static func buffers(from pcm: [Int16], format: AVAudioFormat) -> [AVAudioPCMBuffer] {
        let chunk = Int(sampleRate * 0.1)
        var out: [AVAudioPCMBuffer] = []
        var i = 0
        while i < pcm.count {
            let n = min(chunk, pcm.count - i)
            guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { break }
            b.frameLength = AVAudioFrameCount(n)
            let dst = b.floatChannelData![0]
            for k in 0..<n { dst[k] = Float(pcm[i + k]) / 32768 }
            out.append(b)
            i += n
        }
        return out
    }

    private func schedule(_ buffers: [AVAudioPCMBuffer], line: Int) throws {
        try startIfNeeded()
        if fifo.isEmpty { headStart = CACurrentMediaTime() + engine.outputNode.presentationLatency; lastPlayedAt = CACurrentMediaTime() }   // after an underrun too
        for b in buffers {
            fifo.append(Pending(line: line, buffer: b))
            node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self, generation] _ in
                DispatchQueue.main.async { if self?.generation == generation { self?.bufferPlayed() } }
            }
        }
    }

    private func startIfNeeded() throws {
        guard !running else { return }
        engine.mainMixerNode.outputVolume = muted ? 0 : 1
        engine.prepare()
        try engine.start()
        node.play()
        running = true
        // Always on the main run loop, whichever thread called (a timer on a thread without a run loop never fires).
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.rebuildAfterConfigurationChange()
        }
    }

    /// The output device changed: the engine stopped itself. Restart it and schedule the unplayed audio again.
    private func rebuildAfterConfigurationChange() {
        guard running else { return }
        FileHandle.standardError.write(Data("voice: audio output changed or stalled; restarting the engine with \(fifo.count) buffer(s) still to play\n".utf8))
        generation += 1
        node.stop()
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = muted ? 0 : 1
        engine.prepare()
        do { try engine.start() } catch {
            FileHandle.standardError.write(Data("voice: the engine could not restart: \(error.localizedDescription)\n".utf8))
            onError?(error); return
        }
        node.play()
        headStart = CACurrentMediaTime() + engine.outputNode.presentationLatency
        lastPlayedAt = CACurrentMediaTime()
        for p in fifo {
            node.scheduleBuffer(p.buffer, completionCallbackType: .dataPlayedBack) { [weak self, generation] _ in
                DispatchQueue.main.async { if self?.generation == generation { self?.bufferPlayed() } }
            }
        }
        onRebuild?()
    }

    // MARK: Progress

    private func bufferPlayed() {
        guard !fifo.isEmpty else { return }
        let now = CACurrentMediaTime()
        let done = fifo.removeFirst()
        lastPlayedAt = now
        stallRestarts = 0
        guard var line = lines[done.line] else { return }
        line.completedFrames += Int(done.buffer.frameLength)
        line.buffersLeft -= 1
        lines[done.line] = line
        headStart = fifo.isEmpty ? nil : now
        onProgress?(Double(line.completedFrames) / Self.sampleRate, now)
        if line.buffersLeft == 0, line.ended, !line.finished {
            lines[done.line]!.finished = true
            events?.lineFinished(line.index, at: now)
            lines[done.line] = nil
            advanceIfDone()
        }
        if let head = fifo.first, var next = lines[head.line], !next.started {
            next.started = true; lines[head.line] = next
            events?.lineStarted(next.index, at: now)
        }
    }

    /// When the sentence being scheduled has ended, release the next sentence's held audio.
    private func advanceIfDone() {
        while let cur = lines[scheduling], cur.ended, held[scheduling] == nil {
            scheduling += 1
            if !gated || released.contains(scheduling), let buffers = held.removeValue(forKey: scheduling) { try? schedule(buffers, line: scheduling) }
        }
        // A sentence that ended with no audio and nothing left to play finishes at once.
        if let cur = lines[scheduling - 1], cur.ended, cur.buffersLeft == 0, !cur.finished {
            lines[scheduling - 1]!.finished = true
            events?.lineFinished(cur.index, at: CACurrentMediaTime())
            lines[scheduling - 1] = nil
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        // The safety release counts only while the voice is silent and waiting for this sentence's drawing.
        if gated, fifo.isEmpty, held[scheduling] != nil {
            if heldSince == nil { heldSince = now }
            if let since = heldSince, now - since > Self.gateTimeout {
                FileHandle.standardError.write(Data("voice: line \(scheduling) played without its drawing (waited \(Self.gateTimeout) s)\n".utf8))
                release(scheduling)
            }
        } else {
            heldSince = nil
        }
        // Watchdog: audio is queued but nothing has finished playing for well past the head buffer's length (the engine stopped
        // without a configuration-change notice, or its completions stopped): restart it and play the rest, instead of falling
        // silent mid-sentence.
        if let head = fifo.first, let last = lastPlayedAt,
           now - last > Double(head.buffer.frameLength) / Self.sampleRate + 1.5 || !engine.isRunning {
            stallRestarts += 1
            guard stallRestarts <= 3 else {
                lastPlayedAt = nil
                onError?(NSError(domain: "ORE.voice", code: 1, userInfo: [NSLocalizedDescriptionKey: "Audio stopped playing and could not be restarted."]))
                return
            }
            rebuildAfterConfigurationChange()
            return
        }
        guard let head = fifo.first, var line = lines[head.line], let start = headStart, now >= start else {
            emitLevel(0)
            return
        }
        if !line.started {
            line.started = true
            events?.lineStarted(line.index, at: start)
        }
        let inBuffer = min(Double(head.buffer.frameLength) / Self.sampleRate, max(0, now - start))
        if onLevel != nil, let channel = head.buffer.floatChannelData?[0] {
            let end = Int(head.buffer.frameLength)
            let frame = Int(inBuffer * Self.sampleRate)
            let lower = max(0, frame - 180)
            let upper = min(end, frame + 180)
            if lower < upper {
                var sum: Float = 0
                for index in lower..<upper { sum += channel[index] * channel[index] }
                emitLevel(min(1, sqrt(sum / Float(upper - lower)) * 4))
            }
        }
        let position = Double(line.completedFrames) / Self.sampleRate + inBuffer
        onProgress?(position, now)
        while line.nextWord < line.wordOffsets.count, position >= line.wordOffsets[line.nextWord] {
            events?.wordReached(line: line.index, word: line.nextWord, at: now)
            line.nextWord += 1
        }
        lines[head.line] = line
    }

    private func emitLevel(_ level: Float) {
        guard let onLevel, lastLevel != level else { return }
        lastLevel = level
        onLevel(level)
    }
}

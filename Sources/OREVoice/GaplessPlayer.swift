import Foundation
import AVFoundation
import QuartzCore

public protocol VoiceEvents: AnyObject {
    /// The first audible sample of the sentence (device latency included). `at` is on `CACurrentMediaTime`.
    func lineStarted(_ index: Int, at: Double)
    func wordReached(line: Int, word: Int, at: Double)
    func lineFinished(_ index: Int, at: Double)
}

/// Plays sentences back to back on ONE audio node, so the next sentence follows the previous with no gap and no
/// device restart. Events follow what the output reports as played back, not timers: a stalled stream stops progress.
public final class GaplessPlayer {
    private struct Line {
        var index: Int
        var frames: Int
        var wordOffsets: [Double]
        var buffersLeft: Int
        var completedFrames = 0
        var nextWord = 0
        var started = false
    }
    private struct Pending { var line: Int; var frames: Int }

    public static let sampleRate = TTSChunkParser.sampleRate
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: TTSChunkParser.sampleRate, channels: 1, interleaved: false)!
    private weak var events: VoiceEvents?
    private var lines: [Int: Line] = [:]
    private var fifo: [Pending] = []
    private var headStart: Double?
    private var timer: Timer?
    private var running = false
    /// Silent mode for tests: the engine runs but nothing is audible.
    public var muted = false

    public init(events: VoiceEvents) {
        self.events = events
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    deinit { stop() }

    /// Queue a synthesized sentence. Call on the main queue. `pcm` is 16-bit 24 kHz mono.
    public func enqueue(index: Int, pcm: [Int16], wordOffsets: [Double]) throws {
        guard !pcm.isEmpty else { return }
        try startIfNeeded()
        // Split into short buffers so progress is observable inside a sentence.
        let chunk = Int(Self.sampleRate * 0.1)
        var buffers: [AVAudioPCMBuffer] = []
        var i = 0
        while i < pcm.count {
            let n = min(chunk, pcm.count - i)
            guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { break }
            b.frameLength = AVAudioFrameCount(n)
            let dst = b.floatChannelData![0]
            for k in 0..<n { dst[k] = Float(pcm[i + k]) / 32768 }
            buffers.append(b)
            i += n
        }
        lines[index] = Line(index: index, frames: pcm.count, wordOffsets: wordOffsets, buffersLeft: buffers.count)
        for b in buffers {
            fifo.append(Pending(line: index, frames: Int(b.frameLength)))
            node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                DispatchQueue.main.async { self?.bufferPlayed() }
            }
        }
    }

    public func stop() {
        timer?.invalidate(); timer = nil
        node.stop(); engine.stop()
        running = false; fifo.removeAll(); lines.removeAll(); headStart = nil
    }

    private func startIfNeeded() throws {
        guard !running else { return }
        engine.mainMixerNode.outputVolume = muted ? 0 : 1
        engine.prepare()
        try engine.start()
        node.play()
        running = true
        let latency = engine.outputNode.presentationLatency
        headStart = CACurrentMediaTime() + latency
        // Always on the main run loop, whichever thread called enqueue (a timer on a thread without a run loop never fires).
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func bufferPlayed() {
        guard !fifo.isEmpty else { return }
        let now = CACurrentMediaTime()
        let done = fifo.removeFirst()
        guard var line = lines[done.line] else { return }
        line.completedFrames += done.frames
        line.buffersLeft -= 1
        lines[done.line] = line
        headStart = now
        if line.buffersLeft == 0 {
            events?.lineFinished(line.index, at: now)
            lines[done.line] = nil
        }
        // The next buffer starts right now: it may be the first of the next sentence.
        if let head = fifo.first, var next = lines[head.line], !next.started {
            next.started = true; lines[head.line] = next
            events?.lineStarted(next.index, at: now)
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        guard let head = fifo.first, var line = lines[head.line], let start = headStart, now >= start else { return }
        if !line.started {
            line.started = true
            events?.lineStarted(line.index, at: start)
        }
        let inBuffer = min(Double(head.frames) / Self.sampleRate, max(0, now - start))
        let position = Double(line.completedFrames) / Self.sampleRate + inBuffer
        while line.nextWord < line.wordOffsets.count, position >= line.wordOffsets[line.nextWord] {
            events?.wordReached(line: line.index, word: line.nextWord, at: now)
            line.nextWord += 1
        }
        lines[head.line] = line
    }
}

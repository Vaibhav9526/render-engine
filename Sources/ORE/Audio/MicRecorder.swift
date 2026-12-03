import Foundation
import AVFoundation

/// Records the default microphone to 16 kHz mono PCM, ready for speech-to-text.
public final class MicRecorder {
    public static let sampleRate = 16000
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var samples: [Int16] = []
    private let lock = NSLock()
    public private(set) var isRecording = false
    /// Smoothed loudness 0...1 of the most recent audio, for the listening animation.
    public private(set) var level: Float = 0

    public init() {}

    public static func requestPermission(_ done: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
    }

    public func start() throws {
        guard !isRecording else { return }
        lock.lock(); samples = []; lock.unlock()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Self.sampleRate), channels: 1, interleaved: true),
              let conv = AVAudioConverter(from: inFormat, to: outFormat) else { throw EngineError("cannot convert microphone format") }
        converter = conv
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buffer, _ in
            guard let self, let conv = self.converter else { return }
            let ratio = Double(Self.sampleRate) / inFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
            var consumed = false
            var error: NSError?
            conv.convert(to: out, error: &error) { _, status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, let ch = out.int16ChannelData else { return }
            let chunk = Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength)))
            self.lock.lock(); self.samples.append(contentsOf: chunk); self.lock.unlock()
            let meanSquare = chunk.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(chunk.count, 1))
            let rms = Float((meanSquare.squareRoot() / 32768).clamped(to: 0...1))
            self.level = self.level * 0.6 + min(rms * 8, 1) * 0.4
        }
        engine.prepare()
        try engine.start()
        isRecording = true
    }

    /// Stop and return everything captured as a WAV file.
    public func stop() -> Data {
        guard isRecording else { return WAV.encode([], sampleRate: Self.sampleRate) }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        lock.lock(); defer { lock.unlock() }
        return WAV.encode(samples, sampleRate: Self.sampleRate)
    }

    public var recordedSeconds: Double {
        lock.lock(); defer { lock.unlock() }
        return Double(samples.count) / Double(Self.sampleRate)
    }
}

private extension Double {
    func clamped(to r: ClosedRange<Double>) -> Double { min(max(self, r.lowerBound), r.upperBound) }
}

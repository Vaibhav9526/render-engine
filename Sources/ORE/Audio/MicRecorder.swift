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

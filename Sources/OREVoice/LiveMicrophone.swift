import AVFoundation
import Foundation

/// Captures the microphone as a live stream of 16 kHz, 16-bit, mono PCM (for streaming speech to text) and keeps the whole
/// recording so it can be uploaded as a fallback.
public final class LiveMicrophone {
    /// Called on the audio thread with each ~100 ms chunk.
    public var onChunk: ((Data) -> Void)?
    /// Called on the audio thread with a 0...1 level.
    public var onLevel: ((Float) -> Void)?

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private var recording = Data()
    private var running = false
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    public init() {}

    public func start() throws {
        guard !running else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceError("No microphone is available.") }
        converter = nil
        lock.lock(); recording = Data(); lock.unlock()
        // format nil: tap whatever the input delivers right now. Passing the format read a moment earlier crashed the app with
        // "Failed to create tap due to format mismatch" when a Bluetooth headset switched to its 16 kHz call mode on mic start.
        // The converter is built from the first real buffer.
        input.installTap(onBus: 0, bufferSize: 1_600, format: nil) { [weak self] buffer, _ in self?.process(buffer) }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
        running = true
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        if converter == nil || converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: target) }
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true; status.pointee = .haveData; return buffer
        }
        guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }
        let data = Data(bytes: samples, count: Int(out.frameLength) * 2)
        lock.lock(); recording.append(data); lock.unlock()
        // Level from this chunk's peak.
        // Int, not Int16: abs(-32768) overflows an Int16 and trapped the app on a loud peak.
        var peak = 0
        for i in 0..<Int(out.frameLength) { peak = max(peak, abs(Int(samples[i]))) }
        onLevel?(min(1, Float(peak) / 12_000))
        onChunk?(data)
    }

    /// Stops and returns everything recorded as raw PCM.
    @discardableResult
    public func stop() -> Data {
        guard running else { return Data() }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
        lock.lock(); defer { lock.unlock() }
        return recording
    }

    /// The recording as a WAV file (for the upload fallback).
    public static func wav(fromPCM pcm: Data, sampleRate: Int = 16_000) -> Data {
        var wav = Data()
        func put32(_ v: UInt32) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 4)) }
        func put16(_ v: UInt16) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 2)) }
        wav.append(contentsOf: Array("RIFF".utf8)); put32(UInt32(36 + pcm.count)); wav.append(contentsOf: Array("WAVEfmt ".utf8))
        put32(16); put16(1); put16(1); put32(UInt32(sampleRate)); put32(UInt32(sampleRate * 2)); put16(2); put16(16)
        wav.append(contentsOf: Array("data".utf8)); put32(UInt32(pcm.count)); wav.append(pcm)
        return wav
    }
}

import Foundation
import AVFoundation

public enum UISound: String, CaseIterable {
    case listenStart = "listen_start", listenStop = "listen_stop", done, error
    case cursorWhoosh = "cursor_whoosh", cardAppear = "card_appear", buildPop = "build_pop", notchOpen = "notch_open"
}

/// Plays the UI sounds through one shared engine. The files in `Resources/Sounds` were generated with ElevenLabs sound
/// effects; if one is missing the synthesised version is used. Safe to call from the main thread.
public final class SoundPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynth.sampleRate, channels: 1)!
    private var buffers: [UISound: AVAudioPCMBuffer] = [:]
    private var penSample: AVAudioPCMBuffer?
    private var started = false
    public var volume: Float = 1 { didSet { node.volume = volume } }

    public init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    /// Decode a bundled sound into the engine's mono format, or nil if the file is not there.
    static func loadBundled(_ name: String, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "mp3", subdirectory: "Sounds"),
              let file = try? AVAudioFile(forReading: url),
              let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return nil }
        do { try file.read(into: input) } catch { return nil }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * format.sampleRate / file.processingFormat.sampleRate) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return input
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }

    /// Frame count of a decoded bundled sound (0 if missing). Lets tests check the resources without audio hardware.
    public static func loadBundledForTests(_ name: String, format: AVAudioFormat) -> Int {
        Int(loadBundled(name, format: format)?.frameLength ?? 0)
    }

    private func buffer(_ samples: [Float]) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        b.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return b
    }

    private func ensureStarted() {
        guard !started else { return }
        do { try engine.start(); node.play(); started = true } catch {
            FileHandle.standardError.write(Data("audio engine failed to start: \(error)\n".utf8))
        }
    }

    private func synthFallback(_ sound: UISound) -> [Float] {
        switch sound {
        case .listenStart: return SoundSynth.listenStart()
        case .listenStop: return SoundSynth.listenStop()
        case .done: return SoundSynth.done()
        case .error: return SoundSynth.error()
        case .cursorWhoosh, .cardAppear, .buildPop, .notchOpen: return SoundSynth.note(frequency: 880, duration: 0.12, gain: 0.15)
        }
    }

    public func play(_ sound: UISound) {
        ensureStarted()
        let b: AVAudioPCMBuffer
        if let cached = buffers[sound] { b = cached } else {
            b = Self.loadBundled(sound.rawValue, format: format) ?? buffer(synthFallback(sound))
            buffers[sound] = b
        }
        node.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
    }

    /// A pen scratch lasting `duration` seconds: a random slice of the recorded marker sound with short fades.
    public func penScratch(duration: Double, delay: Double = 0) {
        ensureStarted()
        if penSample == nil { penSample = Self.loadBundled("pen_scratch", format: format) }
        let b: AVAudioPCMBuffer
        if let sample = penSample {
            let frames = min(Int(duration * SoundSynth.sampleRate), Int(sample.frameLength))
            let spare = Int(sample.frameLength) - frames
            let start = spare > 0 ? Int.random(in: 0...spare) : 0
            let slice = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
            slice.frameLength = AVAudioFrameCount(frames)
            let src = sample.floatChannelData![0], dst = slice.floatChannelData![0]
            let fadeIn = Int(0.01 * SoundSynth.sampleRate), fadeOut = Int(0.08 * SoundSynth.sampleRate)
            for i in 0..<frames {
                let g = min(1, Float(i) / Float(max(fadeIn, 1)), Float(frames - i) / Float(max(fadeOut, 1)))
                dst[i] = src[start + i] * g
            }
            b = slice
        } else {
            b = buffer(SoundSynth.penScratch(duration: duration, seed: UInt64(duration * 1000)))
        }
        if delay <= 0.001 {
            node.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.node.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
            }
        }
    }
}

import Foundation
import AVFoundation

public enum UISound { case listenStart, listenStop, done, error }

/// Plays synthesised sounds through one shared engine. Safe to call from the main thread.
public final class SoundPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynth.sampleRate, channels: 1)!
    private var buffers: [UISound: AVAudioPCMBuffer] = [:]
    private var started = false
    public var volume: Float = 1 { didSet { node.volume = volume } }

    public init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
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

    public func play(_ sound: UISound) {
        ensureStarted()
        let b: AVAudioPCMBuffer
        if let cached = buffers[sound] { b = cached } else {
            let samples: [Float]
            switch sound {
            case .listenStart: samples = SoundSynth.listenStart()
            case .listenStop: samples = SoundSynth.listenStop()
            case .done: samples = SoundSynth.done()
            case .error: samples = SoundSynth.error()
            }
            b = buffer(samples)
            buffers[sound] = b
        }
        node.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
    }

    /// A pen scratch lasting `duration` seconds, starting `delay` seconds from now.
    public func penScratch(duration: Double, delay: Double = 0) {
        ensureStarted()
        let b = buffer(SoundSynth.penScratch(duration: duration, seed: UInt64(duration * 1000)))
        if delay <= 0.001 {
            node.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.node.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
            }
        }
    }
}

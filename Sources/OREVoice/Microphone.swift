import AVFoundation
import Foundation

/// Records a held question as mono WAV and reports the live microphone level.
@MainActor
public final class Microphone {
    public var onLevel: ((Float) -> Void)?
    private var recorder: AVAudioRecorder?
    private var directory: URL?
    private var meter: Timer?

    public init() {}

    public func start() throws {
        guard recorder == nil else { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ore-mic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        do {
            let location = directory.appendingPathComponent("question.wav")
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ]
            let recorder = try AVAudioRecorder(url: location, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.prepareToRecord(), recorder.record() else { throw VoiceError("The microphone could not start.") }
            self.recorder = recorder
            self.directory = directory
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.readLevel() }
            }
            RunLoop.main.add(timer, forMode: .common)
            meter = timer
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    public func finish() throws -> Data? {
        guard let recorder else { return nil }
        let length = recorder.currentTime
        recorder.stop()
        defer { cancel() }
        guard length >= 0.25 else { return nil }
        return try Data(contentsOf: recorder.url)
    }

    public func cancel() {
        meter?.invalidate()
        meter = nil
        recorder?.stop()
        recorder = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
    }

    private func readLevel() {
        guard let recorder else { return }
        recorder.updateMeters()
        let level = recorder.averagePower(forChannel: 0)
        onLevel?(min(1, pow(10, level / 20) * 6))
    }
}

import Foundation

/// Streaming speech to text over the ElevenLabs realtime websocket. Open it when the key goes down, feed it 16 kHz 16-bit mono
/// PCM as it is recorded (chunks sent before the session is ready are held and sent in order), and on release call `finish()`:
/// only the last fraction of a second is left to transcribe, instead of uploading and waiting for a whole file.
public final class RealtimeTranscriber {
    public struct Config {
        public var apiKey: String
        public var language: String?
        public var modelID = "scribe_v2_realtime"
        public init(apiKey: String, language: String? = nil) { self.apiKey = apiKey; self.language = language }
    }

    public var onPartial: ((String) -> Void)?
    public private(set) var failure: String?

    private let config: Config
    private let session = URLSession(configuration: .default)
    private var task: URLSessionWebSocketTask?
    private let lock = NSLock()
    private var ready = false
    private var closed = false
    private var pending: [Data] = []
    private var committed: [String] = []
    private var waiter: CheckedContinuation<Void, Never>?
    private var finalReceived = false
    public private(set) var connectedAt: Date?
    public private(set) var openedAt: Date?

    public init(config: Config) { self.config = config }

    // MARK: Messages (pure, tested)

    public static func chunkMessage(pcm: Data, commit: Bool, sampleRate: Int = 16_000) -> String {
        "{\"message_type\":\"input_audio_chunk\",\"audio_base_64\":\"\(pcm.base64EncodedString())\",\"commit\":\(commit),\"sample_rate\":\(sampleRate)}"
    }

    public enum ServerMessage: Equatable {
        case sessionStarted
        case partial(String)
        case committed(String)
        case error(String)
        case other
    }

    public static func parse(_ text: String) -> ServerMessage {
        guard let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = object["message_type"] as? String else { return .other }
        switch kind {
        case "session_started": return .sessionStarted
        case "partial_transcript": return .partial((object["text"] as? String) ?? "")
        case "committed_transcript": return .committed((object["text"] as? String) ?? "")
        default:
            if kind.contains("error") || object["error"] != nil { return .error((object["error"] as? String) ?? (object["message"] as? String) ?? kind) }
            return .other
        }
    }

    // MARK: Connection

    public func connect() {
        var components = URLComponents(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime")!
        var items = [URLQueryItem(name: "model_id", value: config.modelID), URLQueryItem(name: "audio_format", value: "pcm_16000"),
                     URLQueryItem(name: "commit_strategy", value: "manual")]
        if let language = config.language, !language.isEmpty { items.append(URLQueryItem(name: "language_code", value: language)) }
        // TODO(dictionary key terms): pass the learned replacement words (DictationDictionary.keyTerms) here if the ElevenLabs
        // realtime speech-to-text API documents a parameter for them. Not verified, so nothing is sent; the learned words are
        // applied locally after transcription instead (DictationText.prepare(_:replacing:)).
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.setValue(config.apiKey, forHTTPHeaderField: "xi-api-key")
        let task = session.webSocketTask(with: request)
        lock.lock(); self.task = task; openedAt = Date(); lock.unlock()
        task.resume()
        receive()
    }

    private func receive() {
        lock.lock(); let task = self.task; let isClosed = closed; lock.unlock()
        guard let task, !isClosed else { return }
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.lock.lock()
                if self.failure == nil, !self.closed { self.failure = error.localizedDescription }
                let waiter = self.waiter; self.waiter = nil
                self.lock.unlock()
                waiter?.resume()
            case .success(let message):
                if case .string(let text) = message { self.handle(Self.parse(text)) }
                self.receive()
            }
        }
    }

    private func handle(_ message: ServerMessage) {
        switch message {
        case .sessionStarted:
            lock.lock()
            ready = true; connectedAt = Date()
            let queued = pending; pending = []
            let task = self.task
            lock.unlock()
            for chunk in queued { task?.send(.string(Self.chunkMessage(pcm: chunk, commit: false))) { _ in } }
        case .partial(let text):
            onPartial?(text)
        case .committed(let text):
            lock.lock()
            if !text.isEmpty { committed.append(text) }
            finalReceived = true
            let waiter = self.waiter; self.waiter = nil
            lock.unlock()
            waiter?.resume()
        case .error(let message):
            lock.lock()
            failure = message
            let waiter = self.waiter; self.waiter = nil
            lock.unlock()
            waiter?.resume()
        case .other: break
        }
    }

    /// Audio as it is recorded (16 kHz, 16-bit, mono, little endian). Safe to call from any thread.
    public func send(pcm: Data) {
        guard !pcm.isEmpty else { return }
        lock.lock()
        if closed { lock.unlock(); return }
        guard ready, let task else { pending.append(pcm); lock.unlock(); return }
        lock.unlock()
        task.send(.string(Self.chunkMessage(pcm: pcm, commit: false))) { _ in }
    }

    /// Ends the utterance: commits and waits (up to `timeout` seconds) for the final text. Nil if the stream failed, so the
    /// caller can fall back to uploading the recording.
    public func finish(timeout: Double = 4) async -> String? {
        lock.lock()
        if let failure, committed.isEmpty { _ = failure; lock.unlock(); close(); return nil }
        lock.unlock()
        // A short tail of silence with commit=true ends the utterance.
        let tail = Data(count: 3_200)
        let alreadyReady: Bool = { lock.lock(); defer { lock.unlock() }; return ready }()
        if alreadyReady { task?.send(.string(Self.chunkMessage(pcm: tail, commit: true))) { _ in } }
        else {
            // Never connected in time: wait briefly for the session, then commit.
            for _ in 0..<20 where !{ lock.lock(); defer { lock.unlock() }; return ready }() { try? await Task.sleep(nanoseconds: 100_000_000) }
            task?.send(.string(Self.chunkMessage(pcm: tail, commit: true))) { _ in }
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [self] in
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    lock.lock()
                    if finalReceived || failure != nil { lock.unlock(); continuation.resume() }
                    else { waiter = continuation; lock.unlock() }
                }
            }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000)) }
            await group.next()
            group.cancelAll()
        }
        lock.lock()
        let text = committed.joined(separator: " ")
        let failed = failure != nil && committed.isEmpty
        let leftover = waiter; waiter = nil
        lock.unlock()
        leftover?.resume()
        close()
        return failed ? nil : text
    }

    public func cancel() { close() }

    private func close() {
        lock.lock(); closed = true; let task = self.task; lock.unlock()
        task?.cancel(with: .goingAway, reason: nil)
    }
}

import Foundation

public enum GeminiLiveError: LocalizedError, Equatable {
    case invalidKey, quota, disconnected, timedOut, invalidMessage, playback, inputBacklog

    public var errorDescription: String? {
        switch self {
        case .invalidKey: return "Gemini Live rejected the API key. Check the Gemini key in Settings."
        case .quota: return "Gemini Live quota was reached. Try again later."
        case .disconnected: return "The Gemini Live connection closed. Try again."
        case .timedOut: return "Gemini Live stopped responding. Try again."
        case .invalidMessage: return "Gemini Live sent an unreadable response."
        case .playback: return "The Gemini Live voice could not play."
        case .inputBacklog: return "Gemini Live could not keep up with the microphone."
        }
    }

    /// Classify provider details and discard them. A response or close reason can echo credentials.
    static func classify(code: Int?, status: String = "", message: String = "") -> Self {
        let detail = (status + " " + message).lowercased()
        if code == 429 || code == 8 || detail.contains("resource_exhausted") || detail.contains("quota")
            || detail.contains("rate limit") { return .quota }
        if [401, 403, 7, 16].contains(code) || detail.contains("api key") || detail.contains("api_key")
            || detail.contains("unauthenticated") || detail.contains("permission_denied") { return .invalidKey }
        return .disconnected
    }
}

public enum GeminiLiveEvent {
    case inputTranscript(String)
    case interimInputTranscript(String)
    case outputTranscript(String, audioOffset: Double)
    /// The start of this received chunk on the eventual playback timeline.
    case audioChunk(offset: Double, samples: Int)
    case playback(position: Double, at: Double)
    case level(Float)
    case cancelDraws([String])
    case finished
    case interrupted
    case failed(GeminiLiveError)
}

private final class LiveSocketDelegate: NSObject, URLSessionTaskDelegate {
    // Keep the custom credential header on the original WebSocket host.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Push-to-talk transport and native PCM playback. Microphone chunks are passed in order on the main actor.
/// The caller owns UI, prompt construction, credentials and rendering.
@MainActor
public final class GeminiLiveSession: VoiceEvents {
    public static let model = "gemini-4-live"
    public static let endpoint = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!

    public var onEvent: ((GeminiLiveEvent) -> Void)?
    /// Validate and queue beats locally. Return true when at least one beat was accepted.
    public var onDraw: ((_ id: String, _ jsonl: String, _ audioOffset: Double) -> Bool)?

    private enum Turn { case idle, listening, answering, draining }

    private let key: String
    private let instruction: () -> String
    private let endpoint: URL
    private let network: URLSession
    private let muted: Bool
    private var socket: URLSessionWebSocketTask?
    private var writeTask: Task<Void, Never>?
    private var setupTimeout: Task<Void, Never>?
    private var replyTimeout: Task<Void, Never>?
    private var ready = false
    private var outbox: [String] = []
    private var resumptionHandle: String?
    private var sessionInstruction: String?
    private var offeredHandle = false
    private var goAway = false
    private var turn = Turn.idle
    private var latestChunkOffset = 0.0
    private var sampleCount = 0
    private var drawIDs = Set<String>()
    private lazy var player: GaplessPlayer = {
        let player = GaplessPlayer(events: self)
        player.muted = muted
        player.onError = { [weak self] _ in self?.fail(.playback) }
        player.onLevel = { [weak self] in self?.onEvent?(.level($0)) }
        player.onProgress = { [weak self] _, position, at in self?.onEvent?(.playback(position: position, at: at)) }
        return player
    }()

    public convenience init(apiKey: String, instruction: @escaping () -> String) {
        self.init(apiKey: apiKey, endpoint: Self.endpoint, muted: false, instruction: instruction)
    }

    // Only the loopback selftest supplies its own endpoint.
    package init(apiKey: String, endpoint: URL, muted: Bool, instruction: @escaping () -> String) {
        key = apiKey
        self.endpoint = endpoint
        self.instruction = instruction
        self.muted = muted
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        network = URLSession(configuration: config, delegate: LiveSocketDelegate(), delegateQueue: nil)
    }

    deinit { network.invalidateAndCancel() }

    public func beginAudio() {
        if turn != .idle { interrupt() }
        turn = .listening
        connect()
        enqueue(["realtimeInput": ["activityStart": [:]]])
    }

    public func appendMicrophone(_ pcm: Data) {
        guard turn == .listening, !pcm.isEmpty, pcm.count.isMultiple(of: 2) else { return }
        enqueue(["realtimeInput": ["audio": ["mimeType": "audio/pcm;rate=16000", "data": pcm.base64EncodedString()]]])
    }

    public func endAudio() {
        guard turn == .listening else { return }
        turn = .answering
        enqueue(["realtimeInput": ["activityEnd": [:]]])
        watchReply()
    }

    public func sendText(_ text: String) {
        if turn != .idle { interrupt() }
        turn = .answering
        connect()
        enqueue(["realtimeInput": ["activityStart": [:]]])
        enqueue(["realtimeInput": ["text": text]])
        enqueue(["realtimeInput": ["activityEnd": [:]]])
        watchReply()
    }

    /// A socket close cancels the remote generation, while the player and pending cues stop immediately.
    /// The next turn can resume from the last safe server checkpoint.
    public func interrupt() {
        guard turn != .idle else { return }
        disconnect()
        resetTurn()
        onEvent?(.interrupted)
    }

    public func close() {
        disconnect()
        resetTurn()
        resumptionHandle = nil
        sessionInstruction = nil
    }

    private func connect() {
        guard socket == nil else { return }
        var request = URLRequest(url: endpoint)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let connection = network.webSocketTask(with: request)
        connection.maximumMessageSize = 2 * 1024 * 1024
        socket = connection
        offeredHandle = resumptionHandle != nil
        let prompt = offeredHandle ? (sessionInstruction ?? instruction()) : instruction()
        sessionInstruction = prompt
        let setup = encode(["setup": [
            "model": "models/" + Self.model,
            "generationConfig": ["responseModalities": ["AUDIO"]],
            "systemInstruction": ["parts": [["text": prompt]]],
            "inputAudioTranscription": [:],
            "outputAudioTranscription": [:],
            "realtimeInputConfig": ["automaticActivityDetection": ["disabled": true],
                                    "activityHandling": "START_OF_ACTIVITY_INTERRUPTS"],
            "sessionResumption": resumptionHandle.map { ["handle": $0] } ?? [:],
            "contextWindowCompression": ["slidingWindow": [:]],
            "tools": [["functionDeclarations": [[
                "name": "draw", "behavior": "NON_BLOCKING",
                "description": "Draw ORE marks as you narrate the corresponding sentence.",
                "parameters": ["type": "OBJECT", "required": ["beats_jsonl"], "properties": [
                    "beats_jsonl": ["type": "STRING", "description": "Say-first ORE beat JSON Lines. Send one line per narrated drawing cue."],
                ]],
            ]]]],
        ]])
        connection.resume()
        setupTimeout = Task { [weak self, weak connection] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self, let connection, self.socket === connection else { return }
            self.connectionFailed(connection, error: .timedOut)
        }
        Task { [weak self] in
            do {
                try await connection.send(.string(setup))
                while !Task.isCancelled {
                    let message = try await connection.receive()
                    guard let self, self.socket === connection else { return }
                    switch message {
                    case let .string(text): self.receive(Data(text.utf8))
                    case let .data(data): self.receive(data)
                    @unknown default: self.fail(.invalidMessage)
                    }
                }
            } catch {
                self?.connectionFailed(connection)
            }
        }
    }

    private func encode(_ message: [String: Any]) -> String {
        // Every value used to construct these frames is JSON-compatible.
        String(decoding: try! JSONSerialization.data(withJSONObject: message), as: UTF8.self)
    }

    private func enqueue(_ message: [String: Any]) {
        // About 20 seconds of typical microphone chunks, including time spent waiting for setup.
        guard outbox.count < 600 else { fail(.inputBacklog); return }
        outbox.append(encode(message))
        drainOutbox()
    }

    private func drainOutbox() {
        guard ready, !outbox.isEmpty, writeTask == nil, let socket else { return }
        writeTask = Task { [weak self] in
            while let next = self?.nextMessage(socket) {
                do { try await socket.send(.string(next)) }
                catch { self?.connectionFailed(socket); return }
            }
        }
    }

    private func nextMessage(_ connection: URLSessionWebSocketTask) -> String? {
        guard connection === socket else { return nil }
        guard !outbox.isEmpty else { writeTask = nil; return nil }
        return outbox.removeFirst()
    }

    private func receive(_ data: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            fail(.invalidMessage); return
        }
        if let error = message["error"] as? [String: Any], let socket {
            connectionFailed(socket, error: .classify(code: error["code"] as? Int, status: error["status"] as? String ?? "",
                                                       message: error["message"] as? String ?? ""))
            return
        }
        if message["setupComplete"] != nil {
            setupTimeout?.cancel()
            ready = true
            drainOutbox()
        }
        if let update = message["sessionResumptionUpdate"] as? [String: Any], update["resumable"] as? Bool == true,
           let handle = update["newHandle"] as? String, !handle.isEmpty {
            resumptionHandle = handle
        }
        if message["goAway"] != nil {
            goAway = true
            if turn == .idle { disconnect() }
        }
        if let content = message["serverContent"] as? [String: Any], turn != .idle { receiveContent(content) }
        if let calls = message["toolCall"] as? [String: Any] { receiveCalls(calls) }
        if let cancellation = message["toolCallCancellation"] as? [String: Any], let ids = cancellation["ids"] as? [String] {
            onEvent?(.cancelDraws(ids))
        }
    }

    private func receiveContent(_ content: [String: Any]) {
        if content["interrupted"] as? Bool == true { interrupt(); return }
        if let input = content["interimInputTranscription"] as? [String: Any], let text = input["text"] as? String {
            onEvent?(.interimInputTranscript(text))
        }
        if let input = content["inputTranscription"] as? [String: Any], let text = input["text"] as? String {
            onEvent?(.inputTranscript(text))
        }
        if turn == .answering, let model = content["modelTurn"] as? [String: Any],
           let parts = model["parts"] as? [[String: Any]] {
            for part in parts where part["thought"] as? Bool != true {
                guard let blob = part["inlineData"] as? [String: String],
                      let mime = blob["mimeType"], mime == "audio/pcm" || mime == "audio/pcm;rate=24000",
                      let base64 = blob["data"], let pcm = Data(base64Encoded: base64),
                      !pcm.isEmpty, pcm.count.isMultiple(of: 2) else { continue }
                latestChunkOffset = Double(sampleCount) / GaplessPlayer.sampleRate
                let samples = pcm.withUnsafeBytes { raw in
                    stride(from: 0, to: raw.count, by: 2).map { Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0, as: Int16.self)) }
                }
                do { try player.append(0, pcm: samples) }
                catch { fail(.playback); return }
                sampleCount += samples.count
                onEvent?(.audioChunk(offset: latestChunkOffset, samples: samples.count))
            }
        }
        if let output = content["outputTranscription"] as? [String: Any], let text = output["text"] as? String {
            let timestamp = (output["startOffset"] as? String).flatMap(Self.seconds) ?? latestChunkOffset
            onEvent?(.outputTranscript(text, audioOffset: timestamp))
        }
        if turn == .answering, content["turnComplete"] as? Bool == true,
           content["interactionStatus"] as? String != "IN_PROGRESS" {
            replyTimeout?.cancel()
            turn = .draining
            player.endLine(0)
        }
    }

    private static func seconds(_ duration: String) -> Double? {
        guard duration.hasSuffix("s"), let value = Double(duration.dropLast()), value.isFinite, value >= 0 else { return nil }
        return value
    }

    private func receiveCalls(_ message: [String: Any]) {
        guard let calls = message["functionCalls"] as? [[String: Any]] else { return }
        let responses: [[String: Any]] = calls.compactMap { call in
            guard let id = call["id"] as? String, let name = call["name"] as? String else { return nil }
            guard drawIDs.insert(id).inserted else { return nil }
            let accepted: Bool
            if turn == .answering, name == "draw", let args = call["args"] as? [String: Any],
               let jsonl = args["beats_jsonl"] as? String, jsonl.utf8.count <= 262_144 {
                accepted = onDraw?(id, jsonl, Double(sampleCount) / GaplessPlayer.sampleRate) == true
            } else { accepted = false }
            return ["id": id, "name": name, "scheduling": "SILENT", "response": ["accepted": accepted]]
        }
        if !responses.isEmpty { enqueue(["toolResponse": ["functionResponses": responses]]) }
    }

    private func watchReply() {
        replyTimeout?.cancel()
        replyTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.fail(.timedOut)
        }
    }

    private func connectionFailed(_ connection: URLSessionWebSocketTask, error: GeminiLiveError? = nil) {
        guard socket === connection else { return }
        let status = (connection.response as? HTTPURLResponse)?.statusCode
        let reason = connection.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let failure = error ?? .classify(code: status, message: reason)
        // If setup rejected an old handle, retry without it. The existing outbox has not been sent.
        if !ready, offeredHandle, (failure == .disconnected || failure == .timedOut) {
            disconnect(keepOutbox: true)
            resumptionHandle = nil
            connect()
        } else if turn == .idle || turn == .draining {
            disconnect()
        } else {
            fail(failure)
        }
    }

    private func disconnect(keepOutbox: Bool = false) {
        let previous = socket
        socket = nil
        // Cancelling the Swift receive task would cancel the WebSocket without a close frame.
        previous?.cancel(with: .normalClosure, reason: nil)
        writeTask = nil
        setupTimeout?.cancel(); setupTimeout = nil
        ready = false
        goAway = false
        if !keepOutbox { outbox.removeAll() }
    }

    private func resetTurn() {
        turn = .idle
        replyTimeout?.cancel(); replyTimeout = nil
        player.stop()
        sampleCount = 0
        latestChunkOffset = 0
        drawIDs.removeAll()
    }

    private func fail(_ error: GeminiLiveError) {
        disconnect()
        resetTurn()
        onEvent?(.failed(error))
    }

    nonisolated public func lineStarted(_ index: Int, at: Double) {}
    nonisolated public func wordReached(line: Int, word: Int, at: Double) {}
    nonisolated public func lineFinished(_ index: Int, at: Double) {
        MainActor.assumeIsolated {
            guard turn == .draining else { return }
            // GaplessPlayer is still unwinding its completion callback. Do not reset it reentrantly.
            Task { [weak self] in
                guard let self, self.turn == .draining else { return }
                self.resetTurn()
                if self.goAway { self.disconnect() }
                self.onEvent?(.finished)
            }
        }
    }
}

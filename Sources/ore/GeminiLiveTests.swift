import CryptoKit
import Foundation
import Network
import OREVoice

/// Minimal loopback WebSocket fixture. The HTTP upgrade is visible so tests can inspect the actual URL and headers.
private final class LiveWebSocketFixture {
    final class Peer {
        private let connection: NWConnection
        private var buffer = Data()
        private var upgraded = false
        private(set) var sawClose = false
        var onRequest: ((String) -> Int)?
        var onMessage: (([String: Any]) -> Void)?

        init(_ connection: NWConnection) { self.connection = connection }

        func start() {
            connection.start(queue: .main)
            read()
        }

        func stop() { connection.cancel() }

        private func read() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
                guard let self else { return }
                if let data { self.buffer.append(data); self.process() }
                if !complete && error == nil { self.read() }
            }
        }

        private func process() {
            if !upgraded {
                guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return }
                let request = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                buffer = Data(buffer[end.upperBound...])
                let status = onRequest?(request) ?? 101
                guard status == 101 else {
                    let response = "HTTP/1.1 \(status) Rejected\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in self?.stop() })
                    return
                }
                guard let key = request.components(separatedBy: "\r\n").first(where: {
                    $0.lowercased().hasPrefix("sec-websocket-key:")
                })?.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) else { return }
                let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
                sendRaw(Data(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" +
                             "Sec-WebSocket-Accept: \(accept)\r\n\r\n").utf8))
                upgraded = true
            }
            while buffer.count >= 2 {
                let bytes = [UInt8](buffer.prefix(14))
                let opcode = bytes[0] & 15
                let masked = bytes[1] & 128 != 0
                let marker = Int(bytes[1] & 127)
                let extra = marker == 126 ? 2 : marker == 127 ? 8 : 0
                let header = 2 + extra + (masked ? 4 : 0)
                guard bytes.count >= header else { return }
                let length = extra == 0 ? marker : bytes[2..<(2 + extra)].reduce(0) { $0 * 256 + Int($1) }
                guard buffer.count >= header + length else { return }
                var body = Data(buffer[header..<(header + length)])
                buffer = Data(buffer.dropFirst(header + length))
                if masked {
                    for i in body.indices { body[i] ^= bytes[2 + extra + (i % 4)] }
                }
                if opcode == 8 { sawClose = true; sendFrame(opcode: 8, body: body); return }
                if opcode == 9 { sendFrame(opcode: 10, body: body); continue }
                if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] { onMessage?(json) }
            }
        }

        func send(_ message: [String: Any], binary: Bool = false) {
            guard let body = try? JSONSerialization.data(withJSONObject: message) else { return }
            sendFrame(opcode: binary ? 2 : 1, body: body)
        }

        func close(code: UInt16, reason: String = "") {
            sendFrame(opcode: 8, body: Data([UInt8(code >> 8), UInt8(code & 255)]) + Data(reason.utf8))
        }

        private func sendFrame(opcode: UInt8, body: Data) {
            var data = Data([128 | opcode])
            if body.count < 126 { data.append(UInt8(body.count)) }
            else { data.append(contentsOf: [126, UInt8(body.count >> 8), UInt8(body.count & 255)]) }
            data.append(body)
            sendRaw(data)
        }

        private func sendRaw(_ data: Data) { connection.send(content: data, completion: .contentProcessed { _ in }) }
    }

    private let listener: NWListener
    var port: UInt16?
    var peers: [Peer] = []
    var status = 101
    var requests: [String] = []
    var messages: [[String: Any]] = []
    var onMessage: ((Peer, [String: Any]) -> Void)?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state { self?.port = self?.listener.port?.rawValue }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            let peer = Peer(connection)
            self.peers.append(peer)
            peer.onRequest = { [weak self] request in
                self?.requests.append(request)
                return self?.status ?? 500
            }
            peer.onMessage = { [weak self, weak peer] message in
                self?.messages.append(message)
                if let peer { self?.onMessage?(peer, message) }
            }
            peer.start()
        }
        listener.start(queue: .main)
    }

    deinit {
        listener.cancel()
        for peer in peers { peer.stop() }
    }
}

@MainActor
func geminiLiveTests() {
    let secret = "offline-marker-this-is-not-an-api-key"
    let cue = #"{"say":"Draw a lever.","marks":[{"do":"card","rect":[20,30,320,200]}]}"#
    let pcm = Data([1, 0, 255, 255, 2, 0])
    func waitFor(_ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }
    func audio(samples: Int) -> [String: Any] {
        ["serverContent": ["modelTurn": ["parts": [["inlineData": [
            "mimeType": "audio/pcm;rate=24000", "data": Data(count: 2 * samples).base64EncodedString(),
        ]]]]]]
    }

    let ran: Bool? = runBlocking {
        guard let server = try? LiveWebSocketFixture(), await waitFor({ server.port != nil }), let port = server.port else { return false }
        let endpoint = URL(string: "ws://127.0.0.1:\(port)/live")!
        let session = GeminiLiveSession(apiKey: secret, endpoint: endpoint, muted: true) { "Test ORE catalog instructions" }
        defer { session.close() }
        var received: [(Double, Int)] = []
        var progress: [Double] = []
        var drawOffsets: [Double] = []
        var transcripts: [String] = []
        var interim = ""
        var captionOffsets: [Double] = []
        var failures: [GeminiLiveError] = []
        var finished = 0
        var interruptions = 0
        session.onEvent = { event in
            switch event {
            case let .audioChunk(offset, samples): received.append((offset, samples))
            case let .playback(position, _): progress.append(position)
            case let .inputTranscript(text): transcripts.append(text)
            case let .interimInputTranscript(text): interim = text
            case let .outputTranscript(text, offset): transcripts.append(text); captionOffsets.append(offset)
            case .finished: finished += 1
            case .interrupted: interruptions += 1
            case let .failed(error): failures.append(error)
            default: break
            }
        }
        session.onDraw = { id, text, offset in
            drawOffsets.append(offset)
            return id == "draw-1" && text == cue
        }
        session.beginAudio()
        session.appendMicrophone(pcm)
        session.appendMicrophone(Data([8, 0]))
        session.endAudio()
        guard await waitFor({ server.messages.count == 1 }), let peer = server.peers.first,
              let setup = server.messages.first?["setup"] as? [String: Any] else { return false }
        let requestLines = server.requests.first?.components(separatedBy: "\r\n") ?? []
        check("Gemini Live sends the key only in the upgrade header",
              requestLines.first == "GET /live HTTP/1.1" && requestLines.contains { $0.lowercased() == "x-goog-api-key: " + secret }
              && requestLines.filter { $0.contains(secret) }.count == 1
              && !GeminiLiveSession.endpoint.absoluteString.contains("?"))
        let generation = setup["generationConfig"] as? [String: [String]]
        let instruction = (setup["systemInstruction"] as? [String: [[String: String]]])?["parts"]?.first?["text"]
        let detection = (setup["realtimeInputConfig"] as? [String: Any])?["automaticActivityDetection"] as? [String: Bool]
        let declaration = (setup["tools"] as? [[String: [[String: Any]]]])?.first?["functionDeclarations"]?.first
        check("Gemini Live setup declares native audio, prompt, manual activity, transcripts and non-blocking draw",
              setup["model"] as? String == "models/gemini-4-live" && generation?["responseModalities"] == ["AUDIO"]
              && instruction == "Test ORE catalog instructions" && detection?["disabled"] == true
              && setup["inputAudioTranscription"] != nil && setup["outputAudioTranscription"] != nil
              && setup["sessionResumption"] != nil && declaration?["name"] as? String == "draw"
              && declaration?["behavior"] as? String == "NON_BLOCKING")
        try? await Task.sleep(for: .milliseconds(50))
        check("Gemini Live waits for setupComplete before microphone frames", server.messages.count == 1)
        peer.send(["setupComplete": [:]])
        guard await waitFor({ server.messages.count >= 5 }) else { return false }
        let input = server.messages.dropFirst().prefix(4).compactMap { $0["realtimeInput"] as? [String: Any] }
        let blobs = input.compactMap { $0["audio"] as? [String: String] }
        check("Gemini Live frames held 16 kHz little-endian PCM in order and preserves activity boundaries",
              input.first?["activityStart"] != nil && input.last?["activityEnd"] != nil
              && blobs.map { $0["mimeType"] } == ["audio/pcm;rate=16000", "audio/pcm;rate=16000"]
              && blobs.map { $0["data"] } == [pcm.base64EncodedString(), Data([8, 0]).base64EncodedString()])
        peer.send(["serverContent": ["interimInputTranscription": ["text": "How does a"]]])
        peer.send(["serverContent": ["inputTranscription": ["text": "How does a lever work?"]]])
        peer.send(audio(samples: 4_800), binary: true)
        peer.send(["toolCall": ["functionCalls": [["id": "draw-1", "name": "draw", "args": ["beats_jsonl": cue]]]]])
        peer.send(audio(samples: 7_200))
        peer.send(["serverContent": ["outputTranscription": ["text": "Draw a lever.", "startOffset": "0.175s"]]])
        peer.send(["sessionResumptionUpdate": ["resumable": true, "newHandle": "fake-checkpoint"]])
        peer.send(["serverContent": ["turnComplete": true]])
        guard await waitFor({ finished == 1 || !failures.isEmpty }), failures.isEmpty else { return false }
        check("Gemini Live plays binary and text PCM chunks in order through the muted device clock",
              received.map { $0.0 } == [0, 0.2] && received.map { $0.1 } == [4_800, 7_200]
              && progress.last == 0.5 && progress == progress.sorted() && progress.contains { $0 > 0.2 && $0 < 0.5 })
        check("Gemini Live receives both transcriptions and timestamps the draw call",
              interim == "How does a" && transcripts == ["How does a lever work?", "Draw a lever."]
              && captionOffsets == [0.175] && drawOffsets == [0.2])
        let response = (server.messages.last?["toolResponse"] as? [String: [[String: Any]]])?["functionResponses"]?.first
        check("Gemini Live acknowledges drawing without interrupting narration",
              response?["id"] as? String == "draw-1" && response?["scheduling"] as? String == "SILENT"
              && (response?["response"] as? [String: Bool])?["accepted"] == true)

        session.sendText("another question")
        guard await waitFor({
            server.messages.dropLast().last?["realtimeInput"] as? [String: String] == ["text": "another question"]
        }) else { return false }
        peer.send(audio(samples: 12_000))
        guard await waitFor({ received.count == 3 && (progress.last ?? 0) < 0.5 }) else { return false }
        session.beginAudio()
        let playedBefore = progress.count
        guard await waitFor({ server.peers.count == 2 && server.messages.last?["setup"] != nil }) else { return false }
        let resumed = (server.messages.last?["setup"] as? [String: Any])?["sessionResumption"] as? [String: String]
        try? await Task.sleep(for: .milliseconds(550))
        check("Gemini Live key-down flushes playback, discards stale events and resumes with the latest checkpoint",
              interruptions == 1 && finished == 1 && progress.count == playedBefore && resumed?["handle"] == "fake-checkpoint")
        let second = server.peers[1]
        second.send(["setupComplete": [:]])
        guard await waitFor({ (server.messages.last?["realtimeInput"] as? [String: Any])?["activityStart"] != nil }) else { return false }
        session.endAudio()
        second.send(["serverContent": ["interrupted": true]])
        guard await waitFor({ interruptions == 2 }) else { return false }
        check("Gemini Live honors server interruption", progress.count == playedBefore && finished == 1)

        for (code, reason, expected) in [
            (UInt16(1008), "Invalid API key " + secret, GeminiLiveError.invalidKey),
            (UInt16(1008), "Quota exceeded " + secret, GeminiLiveError.quota),
            (UInt16(1001), "Closing " + secret, GeminiLiveError.disconnected),
        ] {
            server.onMessage = { peer, message in
                if message["setup"] != nil { peer.send(["setupComplete": [:]]) }
                if (message["realtimeInput"] as? [String: Any])?["activityEnd"] != nil { peer.close(code: code, reason: reason) }
            }
            let before = failures.count
            session.sendText("trigger a close")
            guard await waitFor({ failures.count > before }) else { return false }
            check("Gemini Live maps \(expected) and omits server details from diagnostics",
                  failures.last == expected && failures.last?.localizedDescription.contains(secret) == false)
        }

        for (status, expected) in [(403, GeminiLiveError.invalidKey), (429, GeminiLiveError.quota)] {
            server.status = status
            let before = failures.count
            session.sendText("rejected handshake")
            guard await waitFor({ failures.count > before }) else { return false }
            check("Gemini Live maps HTTP \(status) from an upgrade rejection", failures.last == expected)
        }
        server.status = 101
        server.onMessage = { peer, message in
            if message["setup"] != nil { peer.send(["setupComplete": [:]]) }
            if (message["realtimeInput"] as? [String: Any])?["activityEnd"] != nil {
                peer.send(["sessionResumptionUpdate": ["resumable": true, "newHandle": "expired-checkpoint"]])
                peer.send(["goAway": ["timeLeft": "5s"]])
                peer.send(["serverContent": ["turnComplete": true]])
            }
        }
        session.sendText("finish before GoAway")
        guard await waitFor({ finished == 2 && server.peers.last?.sawClose == true }) else { return false }
        check("Gemini Live closes between turns after GoAway", interruptions == 2)

        var attemptedHandles: [String] = []
        server.onMessage = { peer, message in
            guard let setup = message["setup"] as? [String: Any],
                  let resumption = setup["sessionResumption"] as? [String: String] else { return }
            let handle = resumption["handle"] ?? ""
            attemptedHandles.append(handle)
            if handle.isEmpty { peer.send(["setupComplete": [:]]) }
            else { peer.close(code: 1007, reason: "Expired checkpoint") }
        }
        session.sendText("a question that will be cancelled")
        guard await waitFor({
            server.messages.dropLast().last?["realtimeInput"] as? [String: String] == ["text": "a question that will be cancelled"]
        }) else { return false }
        check("Gemini Live retries a rejected checkpoint with a fresh setup before sending input",
              attemptedHandles == ["expired-checkpoint", ""])
        session.close()
        let closed = await waitFor { server.peers.last?.sawClose == true }
        check("Gemini Live sends a clean close and keeps the credential out of WebSocket messages",
              closed && server.messages.allSatisfy { !String(describing: $0).contains(secret) })
        return true
    }
    check("Gemini Live loopback script completed", ran == true)
}

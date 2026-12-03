import Foundation

/// A long-lived `codex app-server` process speaking JSON-RPC over stdio. It stays warm between questions
/// (no process start-up, MCP/hook start-up paid once) and streams the model's text as it is written.
public final class CodexAppServer {
    public let config: CodexConfig
    private var process: Process?
    private var stdin: FileHandle?
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var turns: [String: TurnWatcher] = [:]
    private var ready = false

    private final class TurnWatcher {
        var onDelta: (String) -> Void
        var done: CheckedContinuation<Void, Error>?
        var finished = false
        init(onDelta: @escaping (String) -> Void) { self.onDelta = onDelta }
    }

    public init(config: CodexConfig = .fromEnvironment()) { self.config = config }

    // MARK: Process and transport

    public func start() async throws {
        if ready { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: config.executable)
        p.arguments = ["app-server"]
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        process = p
        stdin = inPipe.fileHandleForWriting

        let reader = outPipe.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            var buffer = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[buffer.startIndex..<nl]
                    buffer = Data(buffer[buffer.index(after: nl)...])
                    if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                        DispatchQueue.main.async { self?.handle(obj) }
                    }
                }
            }
            DispatchQueue.main.async { self?.processDied() }
        }

        _ = try await request("initialize", ["clientInfo": ["name": "ore", "version": "0.1"]])
        send(["method": "initialized"])
        ready = true
    }

    public func stop() {
        process?.terminate()
        process = nil
        ready = false
    }

    private func send(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        stdin?.write(data + Data([0x0A]))
    }

    private func request(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.main.async {
                let id = self.nextID
                self.nextID += 1
                self.pending[id] = cont
                self.send(["id": id, "method": method, "params": params])
            }
        }
    }

    private func handle(_ m: [String: Any]) {
        if let id = m["id"] as? Int, let cont = pending.removeValue(forKey: id) {
            if let err = m["error"] as? [String: Any] {
                cont.resume(throwing: EngineError("codex app-server: \(err["message"] ?? err)"))
            } else {
                cont.resume(returning: m["result"] as? [String: Any] ?? [:])
            }
            return
        }
        guard let method = m["method"] as? String, let params = m["params"] as? [String: Any],
              let thread = params["threadId"] as? String, let watcher = turns[thread] else { return }
        switch method {
        case "item/agentMessage/delta":
            if let d = params["delta"] as? String { watcher.onDelta(d) }
        case "turn/completed":
            watcher.finished = true
            watcher.done?.resume()
            watcher.done = nil
        case "error":
            watcher.finished = true
            watcher.done?.resume(throwing: EngineError("codex error: \(params["message"] ?? params)"))
            watcher.done = nil
        default: break
        }
    }

    private func processDied() {
        ready = false
        for (_, c) in pending { c.resume(throwing: EngineError("codex app-server exited")) }
        pending = [:]
        for (_, w) in turns { w.done?.resume(throwing: EngineError("codex app-server exited")); w.done = nil }
    }

    // MARK: Asking

    /// Start a fresh thread and run one turn, calling `onDelta` for each streamed chunk of text.
    public func ask(instructions: String, prompt: String, screenshot: URL?, otherScreens: [URL] = [],
                    onDelta: @escaping (String) -> Void) async throws {
        try await start()
        let thread = try await request("thread/start", [
            "model": config.model, "ephemeral": true, "sandbox": "read-only", "approvalPolicy": "never",
            "cwd": FileManager.default.temporaryDirectory.path, "baseInstructions": instructions,
        ])
        guard let threadID = (thread["thread"] as? [String: Any])?["id"] as? String else { throw EngineError("no thread id") }
        let watcher = TurnWatcher(onDelta: onDelta)
        turns[threadID] = watcher
        defer { turns[threadID] = nil }

        var input: [[String: Any]] = [["type": "text", "text": prompt]]
        if let shot = screenshot { input.append(["type": "localImage", "path": shot.path]) }
        input += otherScreens.map { ["type": "localImage", "path": $0.path] }
        _ = try await request("turn/start", ["threadId": threadID, "input": input, "effort": config.reasoningEffort])

        let timeout = Task {
            try await Task.sleep(nanoseconds: UInt64(config.timeout * 1_000_000_000))
            DispatchQueue.main.async {
                if !watcher.finished { watcher.finished = true; watcher.done?.resume(throwing: EngineError("codex timed out")); watcher.done = nil }
            }
        }
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.main.async {
                if watcher.finished { cont.resume() } else { watcher.done = cont }
            }
        }
    }

    public struct StreamStats {
        public var timeToFirstBeat: Double?
        public var total: Double
        public var beats: Int
    }

    /// Ask a question; `onBeat` fires on the main queue for each validated beat as soon as its line is complete.
    @discardableResult
    public func askScene(_ question: String, canvas: SIMD2<Float>, screenshot: URL? = nil,
                         capturedDisplays: String? = nil, otherScreens: [URL] = [],
                         onBeat: @escaping (Beat) -> Void) async throws -> StreamStats {
        let parser = BeatStreamParser(canvas: canvas, liveGuidance: true)
        let t0 = Date()
        var first: Double?
        var count = 0
        func emit(_ beats: [Beat]) {
            for b in beats {
                if first == nil { first = Date().timeIntervalSince(t0) }
                count += 1
                onBeat(b)
            }
        }
        try await ask(instructions: AgentPrompt.instructions(canvas: canvas, streaming: true),
                      prompt: AgentPrompt.user(question: question, capturedDisplays: capturedDisplays),
                      screenshot: screenshot, otherScreens: otherScreens) { emit(parser.feed($0)) }
        emit(parser.finish())
        guard count > 0 else { throw SceneParseError.empty }
        return StreamStats(timeToFirstBeat: first, total: Date().timeIntervalSince(t0), beats: count)
    }
}

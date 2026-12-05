import Foundation

public enum CodexServerError: Error, LocalizedError {
    case executableMissing(String)
    case disconnected
    case busy
    case timeout(String)
    case protocolError(String)

    public var errorDescription: String? {
        switch self {
        case .executableMissing(let name): return "Codex executable not found (\(name))."
        case .disconnected: return "The Codex app server disconnected."
        case .busy: return "A Codex turn is already active."
        case .timeout(let operation): return "Codex timed out during \(operation)."
        case .protocolError(let message): return "Codex app server: \(message)"
        }
    }
}

/// JSON-RPC over stdio. A warm connection serves sequential, ephemeral tutor turns.
@MainActor
public final class CodexAppServer {
    private final class Turn {
        let threadID: String
        let onText: (String) -> Void
        var continuation: CheckedContinuation<Void, Error>?
        var result: Result<Void, Error>?

        init(threadID: String, onText: @escaping (String) -> Void) {
            self.threadID = threadID
            self.onText = onText
        }

        func resolve(_ result: Result<Void, Error>) {
            guard self.result == nil else { return }
            self.result = result
            continuation?.resume(with: result)
            continuation = nil
        }
    }

    private let config: CodexConfig
    private var process: Process?
    private var input: FileHandle?
    private var connectionID: UUID?
    private var opening: (id: UUID, task: Task<Void, Error>)?
    private var ready = false
    private var busy = false
    private var nextRequestID = 0
    private var requests: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var activeTurn: Turn?
    /// A thread opened ahead of the next question with the instructions it will use. Opening a thread is a round trip that carries
    /// the whole 19 KB prompt; doing it while the person is still speaking takes it off the path to the first word.
    private var spare: (instructions: String, task: Task<String, Error>)?

    public init(config: CodexConfig = .fromEnvironment()) { self.config = config }

    deinit {
        if let process, process.isRunning { process.terminate() }
    }

    public func start() async throws {
        try Task.checkCancellation()
        if ready { return }
        if let opening { return try await opening.task.value }
        let id = UUID()
        let task = Task { try await connect(id) }
        opening = (id, task)
        defer { if opening?.id == id { opening = nil } }
        try await task.value
    }

    /// Opens the thread the next `ask` with these instructions will use. Safe to call again; the same instructions reuse the open one.
    public func prepare(instructions: String) {
        if let spare, spare.instructions == instructions { return }
        spare?.task.cancel()
        let task = Task { @MainActor [self] () -> String in
            try await start()
            return try await openThread(instructions)
        }
        spare = (instructions, task)
    }

    private func openThread(_ instructions: String) async throws -> String {
        var params: [String: Any] = [
            "model": config.model, "ephemeral": true, "sandbox": "read-only",
            "approvalPolicy": "never", "cwd": FileManager.default.temporaryDirectory.path,
            "baseInstructions": instructions,
        ]
        if let tier = config.serviceTier { params["serviceTier"] = tier }
        let response = try await request("thread/start", params)
        guard let thread = response["thread"] as? [String: Any], let threadID = thread["id"] as? String else {
            throw CodexServerError.protocolError("missing thread id")
        }
        return threadID
    }

    public func stop() {
        spare?.task.cancel()
        spare = nil
        opening?.task.cancel()
        opening = nil
        disconnect()
    }

    public func ask(instructions: String, prompt: String, attachments: [URL] = [], effort: String? = nil,
                    onText: @escaping (String) -> Void) async throws {
        guard !busy else { throw CodexServerError.busy }
        busy = true
        defer {
            busy = false; activeTurn = nil
            // The next question's thread opens while this answer is being spoken.
            if ready { prepare(instructions: instructions) }
        }
        do {
            try await start()
            var threadID: String?
            var usedSpare = false
            if let waiting = spare, waiting.instructions == instructions {
                spare = nil
                if let id = try? await waiting.task.value { threadID = id; usedSpare = true }
            }
            var started: Turn?
            var messages = [["type": "text", "text": prompt]]
            messages += attachments.map { ["type": "localImage", "path": $0.path] }
            for attempt in 0..<2 {
                let id: String
                if let threadID { id = threadID } else { id = try await openThread(instructions) }
                let candidate = Turn(threadID: id, onText: onText)
                activeTurn = candidate
                do {
                    _ = try await request("turn/start", ["threadId": id, "input": messages, "effort": effort ?? config.reasoningEffort])
                    started = candidate
                    break
                } catch let error as CodexServerError {
                    // A pre-opened thread can have gone stale: open a fresh one once.
                    guard usedSpare, attempt == 0, case .protocolError = error else { throw error }
                    threadID = nil
                    usedSpare = false
                }
            }
            guard let turn = started else { throw CodexServerError.protocolError("the turn did not start") }
            try await wait(for: turn)
        } catch {
            if error is CancellationError { stop() }
            if let serverError = error as? CodexServerError, case .timeout = serverError { stop() }
            throw error
        }
    }

    private func connect(_ id: UUID) async throws {
        try Task.checkCancellation()
        guard let executable = config.executableURL else { throw CodexServerError.executableMissing(config.executable) }
        let process = Process()
        let outbound = Pipe()
        let inbound = Pipe()
        process.executableURL = executable
        process.arguments = ["app-server"]
        process.standardInput = outbound
        process.standardOutput = inbound
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process
        self.input = outbound.fileHandleForWriting
        connectionID = id

        let lines = Self.wireLines(from: inbound.fileHandleForReading)
        Task { [weak self] in
            for await line in lines {
                guard let self, self.connectionID == id else { return }
                self.receive(line)
            }
            if self?.connectionID == id { self?.disconnect() }
        }
        do {
            _ = try await request("initialize", ["clientInfo": ["name": "ore", "version": "0.2"]])
            guard connectionID == id else { throw CodexServerError.disconnected }
            try send(["method": "initialized"])
            ready = true
        } catch {
            if connectionID == id { disconnect() }
            throw error
        }
    }

    /// Keep blocking pipe reads off the UI executor and preserve their event order.
    nonisolated private static func wireLines(from file: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            DispatchQueue.global().async {
                var buffer = Data()
                while true {
                    let chunk = file.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let end = buffer.firstIndex(of: 0x0A) {
                        continuation.yield(Data(buffer[..<end]))
                        buffer.removeSubrange(...end)
                    }
                }
                if !buffer.isEmpty { continuation.yield(buffer) }
                try? file.close()
                continuation.finish()
            }
        }
    }

    private func send(_ message: [String: Any]) throws {
        guard let input else { throw CodexServerError.disconnected }
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0A)
        try input.write(contentsOf: data)
    }

    private func request(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        try Task.checkCancellation()
        let id = nextRequestID
        nextRequestID += 1
        let deadline = Task {
            do { try await Task.sleep(nanoseconds: config.timeoutNanoseconds) } catch { return }
            requests.removeValue(forKey: id)?.resume(throwing: CodexServerError.timeout(method))
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                requests[id] = continuation
                do {
                    try send(["id": id, "method": method, "params": params])
                } catch {
                    requests.removeValue(forKey: id)?.resume(throwing: error)
                }
            }
        }, onCancel: {
            Task { @MainActor in self.requests.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        })
    }

    private func wait(for turn: Turn) async throws {
        try Task.checkCancellation()
        if let result = turn.result { return try result.get() }
        let deadline = Task {
            do { try await Task.sleep(nanoseconds: config.timeoutNanoseconds) } catch { return }
            turn.resolve(.failure(CodexServerError.timeout("turn")))
        }
        defer { deadline.cancel() }
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                if let result = turn.result { continuation.resume(with: result) }
                else { turn.continuation = continuation }
            }
        }, onCancel: {
            Task { @MainActor in turn.resolve(.failure(CancellationError())) }
        })
    }

    private func receive(_ data: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if message["method"] == nil, let id = message["id"] as? Int, let pending = requests.removeValue(forKey: id) {
            if let error = message["error"] as? [String: Any] {
                pending.resume(throwing: CodexServerError.protocolError(error["message"] as? String ?? "request failed"))
            } else {
                pending.resume(returning: message["result"] as? [String: Any] ?? [:])
            }
            return
        }
        guard let method = message["method"] as? String else { return }
        if let id = message["id"] {
            try? send(["id": id, "error": ["code": -32601, "message": "ORE has no handler for \(method)"]])
            return
        }
        guard let turn = activeTurn, turn.result == nil, let params = message["params"] as? [String: Any],
              params["threadId"] as? String == turn.threadID else { return }
        switch method {
        case "item/agentMessage/delta":
            if let delta = params["delta"] as? String { turn.onText(delta) }
        case "turn/completed":
            let reply = params["turn"] as? [String: Any]
            let status = reply?["status"] as? String ?? "unknown"
            if status == "completed" {
                turn.resolve(.success(()))
            } else {
                let details = reply?["error"] as? [String: Any]
                turn.resolve(.failure(CodexServerError.protocolError(details?["message"] as? String ?? "turn ended as \(status)")))
            }
        default: break
        }
    }

    private func disconnect() {
        spare?.task.cancel()
        spare = nil
        connectionID = nil
        ready = false
        try? input?.close()
        input = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        let pending = requests.values
        requests.removeAll()
        for request in pending { request.resume(throwing: CodexServerError.disconnected) }
        activeTurn?.resolve(.failure(CodexServerError.disconnected))
    }
}

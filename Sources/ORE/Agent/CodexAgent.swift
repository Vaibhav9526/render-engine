import Foundation

public struct CodexConfig {
    public var executable: String
    public var model: String
    public var reasoningEffort: String
    /// Give up after this many seconds.
    public var timeout: TimeInterval

    public init(executable: String = CodexConfig.locate() ?? "codex", model: String = "gpt-6.2-sol",
                reasoningEffort: String = "low", timeout: TimeInterval = 120) {
        self.executable = executable
        self.model = model
        self.reasoningEffort = reasoningEffort
        self.timeout = timeout
    }

    public static func locate() -> String? {
        let candidates = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/codex" }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> CodexConfig {
        CodexConfig(model: env["ORE_CODEX_MODEL"] ?? "gpt-6.2-sol", reasoningEffort: env["ORE_CODEX_EFFORT"] ?? "low")
    }
}

/// Reads `codex exec --json` output (one JSON event per line).
public enum CodexEvents {
    /// The text of the last completed `agent_message`, if any.
    public static func finalMessage(from lines: [String]) -> String? {
        var last: String?
        for line in lines {
            guard line.hasPrefix("{"), let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["type"] as? String == "item.completed",
                  let item = obj["item"] as? [String: Any],
                  item["type"] as? String == "agent_message",
                  let text = item["text"] as? String else { continue }
            last = text
        }
        return last
    }
}

/// Asks Codex CLI to answer a question as a drawn, narrated scene.
public final class CodexAgent {
    public let config: CodexConfig
    private var process: Process?

    public init(config: CodexConfig = .fromEnvironment()) { self.config = config }

    public func cancel() { process?.terminate() }

    public func arguments(prompt: String, screenshot: URL?, otherScreens: [URL] = []) -> [String] {
        var args = ["exec", "--json", "--skip-git-repo-check", "--ephemeral", "--ignore-user-config", "--ignore-rules",
                    "--sandbox", "read-only", "-m", config.model, "-c", "model_reasoning_effort=\"\(config.reasoningEffort)\""]
        if let shot = screenshot { args += ["-i", shot.path] }
        for shot in otherScreens { args += ["-i", shot.path] }
        args.append(prompt)
        return args
    }

    /// Run Codex once and return the model's final message text.
    public func complete(prompt: String, screenshot: URL?, otherScreens: [URL] = []) async throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: config.executable)
        p.arguments = arguments(prompt: prompt, screenshot: screenshot, otherScreens: otherScreens)
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice   // codex waits on stdin otherwise
        process = p
        try p.run()

        let deadline = Task {
            try await Task.sleep(nanoseconds: UInt64(config.timeout * 1_000_000_000))
            if p.isRunning { p.terminate() }
        }
        defer { deadline.cancel() }

        let data = await Task.detached { out.fileHandleForReading.readDataToEndOfFile() }.value
        p.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        guard let text = CodexEvents.finalMessage(from: lines) else {
            throw EngineError("codex produced no agent message (exit \(p.terminationStatus))")
        }
        return text
    }

    /// Ask a question and return a validated scene. Retries once, telling the model what was wrong.
    public func scene(for question: String, canvas: SIMD2<Float>, screenshot: URL? = nil,
                      capturedDisplays: String? = nil, otherScreens: [URL] = [], liveGuidance: Bool = false) async throws -> Scene {
        let base = AgentPrompt.instructions(canvas: canvas) + "\n\n"
            + AgentPrompt.user(question: question, capturedDisplays: capturedDisplays)
        let first = try await complete(prompt: base, screenshot: screenshot, otherScreens: otherScreens)
        do { return try SceneValidator.parse(first, canvas: canvas, liveGuidance: liveGuidance) } catch let e as SceneParseError {
            let retry = base + "\n\nYour previous reply was rejected: \(e). Reply with only the corrected JSON object."
            let second = try await complete(prompt: retry, screenshot: screenshot, otherScreens: otherScreens)
            return try SceneValidator.parse(second, canvas: canvas, liveGuidance: liveGuidance)
        }
    }
}

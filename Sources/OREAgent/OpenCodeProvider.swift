import Foundation

public struct OpenCodeConfig {
    public var executable: String
    public var model: String
    public var timeout: TimeInterval

    public init(executable: String = "opencode", model: String = "deepseek-v4.1-flash-free", timeout: TimeInterval = 150) {
        self.executable = executable
        self.model = model
        self.timeout = timeout
    }

    public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> OpenCodeConfig {
        OpenCodeConfig(executable: environment["ORE_OPENCODE_EXECUTABLE"] ?? "opencode",
                       model: environment["ORE_OPENCODE_MODEL"] ?? "deepseek-v4.1-flash-free")
    }

    /// `opencode run -m` wants provider/model; a bare model name lives under the `opencode` provider.
    public var qualifiedModel: String { model.contains("/") ? model : "opencode/" + model }
}

public enum OpenCodeError: Error, LocalizedError {
    case executableMissing(String)
    case timeout(TimeInterval)
    case failed(String)
    case noText

    public var errorDescription: String? {
        switch self {
        case .executableMissing(let name): return "opencode executable not found (\(name))."
        case .timeout(let seconds): return "opencode produced no answer within \(Int(seconds)) s."
        case .failed(let message): return "opencode failed: \(message)"
        case .noText: return "opencode returned no text event."
        }
    }
}

/// Reads the JSON events printed by `opencode run --format json`: step_start, one `text` event, step_finish (or `error`).
/// Tolerant about where the text sits (`part.text`, `text`, `properties.part.text`) because the CLI's schema is not documented.
public enum OpenCodeEvents {
    public struct Result: Equatable {
        public var text = ""
        public var error: String?
        public var events = 0
    }

    public static func parse(_ output: String) -> Result {
        var result = Result()
        for line in output.split(whereSeparator: \.isNewline) {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            result.events += 1
            let type = object["type"] as? String
            if type == "text" {
                let part = (object["part"] as? [String: Any]) ?? ((object["properties"] as? [String: Any])?["part"] as? [String: Any])
                if let text = (part?["text"] as? String) ?? (object["text"] as? String) { result.text += text }
            } else if type == "error" {
                let error = object["error"] as? [String: Any]
                let info = error?["data"] as? [String: Any]
                result.error = (info?["message"] as? String) ?? (error?["message"] as? String) ?? (object["message"] as? String)
                    ?? (error?["name"] as? String) ?? "unknown error"
            }
        }
        return result
    }
}

/// Runs `opencode run --format json -m opencode/<model> "<message>"` in /tmp with only PATH and HOME in its environment.
///
/// HONEST LIMIT: this route does not stream. Measured with the free deepseek model, the CLI prints ONE `text` event with the
/// whole answer at the very end (about 9 s for a short answer, about 58 s for a 3D answer). So `onText` is called once, after
/// the whole answer exists, and the say-first narration starts only then, unlike Codex where the first sentence is spoken
/// while the model is still writing the marks. Screenshots are not supported on this route: they are ignored and a note is
/// logged to stderr (and the free tier should not be sent screenshots anyway).
@MainActor
public final class OpenCodeProvider: AgentProvider {
    private let config: OpenCodeConfig

    public init(config: OpenCodeConfig = .fromEnvironment()) { self.config = config }

    public func ask(instructions: String, prompt: String, attachments: [URL], effort: String?,
                    onText: @escaping (String) -> Void) async throws {
        if !attachments.isEmpty {
            FileHandle.standardError.write(Data("opencode provider: ignoring \(attachments.count) attachment(s); this route has no image input\n".utf8))
        }
        guard let executable = Self.resolve(config.executable) else { throw OpenCodeError.executableMissing(config.executable) }
        let message = instructions + "\n\n" + prompt
        let model = config.qualifiedModel, timeout = config.timeout
        let output = try await Task.detached { try Self.run(executable: executable, model: model, message: message, timeout: timeout) }.value
        let parsed = OpenCodeEvents.parse(output)
        if let error = parsed.error, parsed.text.isEmpty { throw OpenCodeError.failed(error) }
        guard !parsed.text.isEmpty else { throw OpenCodeError.noText }
        onText(parsed.text)
    }

    private static func resolve(_ name: String) -> URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let candidates = name.contains("/") ? [name] :
            (path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"]).map { $0 + "/" + name }
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    /// Arguments are built here so tests can check them without running anything.
    public nonisolated static func arguments(model: String, message: String) -> [String] {
        ["run", "--format", "json", "-m", model, message]
    }

    public nonisolated static func environment(from parent: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env: [String: String] = [:]
        for key in ["PATH", "HOME"] { if let value = parent[key] { env[key] = value } }
        return env
    }

    nonisolated private static func run(executable: URL, model: String, message: String, timeout: TimeInterval) throws -> String {
        let process = Process()
        let out = Pipe()
        process.executableURL = executable
        process.arguments = arguments(model: model, message: message)
        process.environment = environment()
        process.currentDirectoryURL = URL(fileURLWithPath: "/tmp")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let state = TimeoutState()
        let timer = DispatchWorkItem {
            state.fire()
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        if state.fired { throw OpenCodeError.timeout(timeout) }
        return String(decoding: data, as: UTF8.self)
    }
}

private final class TimeoutState: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func fire() { lock.lock(); value = true; lock.unlock() }
    var fired: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

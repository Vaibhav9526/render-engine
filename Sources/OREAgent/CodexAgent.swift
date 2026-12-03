import CoreGraphics
import Foundation
import OREScene

public struct CodexConfig {
    public var executable: String
    public var model: String
    public var reasoningEffort: String
    public var timeout: TimeInterval

    public init(executable: String = "codex", model: String = "gpt-6.2-sol", reasoningEffort: String = "low",
                timeout: TimeInterval = 120) {
        self.executable = executable
        self.model = model
        self.reasoningEffort = reasoningEffort
        self.timeout = timeout
    }

    public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> CodexConfig {
        CodexConfig(executable: environment["ORE_CODEX_EXECUTABLE"] ?? "codex",
                    model: environment["ORE_CODEX_MODEL"] ?? "gpt-6.2-sol",
                    reasoningEffort: environment["ORE_CODEX_EFFORT"] ?? "low")
    }

    var executableURL: URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let candidates = executable.contains("/") ? [executable] :
            (path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"])
                .map { $0 + "/" + executable }
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    var timeoutNanoseconds: UInt64 {
        UInt64((timeout.isFinite ? min(max(timeout, 0.01), 3600) : 120) * 1_000_000_000)
    }
}

public struct AgentScreenshot {
    public let url: URL
    public let display: ScreenshotDisplay

    public init(url: URL, display: ScreenshotDisplay) {
        self.url = url
        self.display = display
    }
}

/// Owns a warm Codex connection and a new parser for each narrated answer.
@MainActor
public final class CodexAgent {
    private let server: CodexAppServer

    public init(config: CodexConfig = .fromEnvironment()) {
        server = CodexAppServer(config: config)
    }

    public func start() async throws { try await server.start() }
    public func stop() { server.stop() }

    public func answer(_ question: String, canvas: CGSize, screenshots: [AgentScreenshot] = [],
                       onEvent: @escaping (BeatStreamEvent) -> Void) async throws {
        let displays = screenshots.map(\.display)
        var parser = BeatStreamParser(canvas: canvas, displays: displays)
        var spoke = false
        func emit(_ events: [BeatStreamEvent]) {
            for event in events {
                if case .sayReady = event { spoke = true }
                onEvent(event)
            }
        }
        do {
            try await server.ask(instructions: AgentPrompt.instructions(canvas: canvas),
                                 prompt: AgentPrompt.user(question: question, displays: displays),
                                 attachments: screenshots.map(\.url)) { emit(parser.feed($0)) }
        } catch {
            // Close already-started narration even when the server stopped partway through its marks.
            emit(parser.finish())
            throw error
        }
        emit(parser.finish())
        guard spoke else { throw CodexServerError.protocolError("the answer contained no usable narration") }
    }
}

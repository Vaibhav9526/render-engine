import Foundation

/// A model backend. It receives the full instructions and the user prompt and delivers the model's raw text (say-first
/// JSON Lines) through `onText`, in as many chunks as the backend can manage. The text then goes to `BeatStreamParser`.
@MainActor
public protocol AgentProvider: AnyObject {
    /// Warm up (open a connection). Backends with nothing to warm up do nothing.
    func start() async throws
    func stop()
    func prepare(instructions: String)
    func ask(instructions: String, prompt: String, attachments: [URL], effort: String?,
             onText: @escaping (String) -> Void) async throws
}

extension AgentProvider {
    /// Open whatever the next `ask` with these instructions needs, ahead of time. Backends with nothing to prepare do nothing.
    public func prepare(instructions: String) {}
    public func start() async throws {}
    public func stop() {}
}

/// The Codex path, unchanged: the app-server streams text deltas as the model writes them.
extension CodexAppServer: AgentProvider {}

public enum AgentProviders {
    public enum Kind: String, Equatable { case codex, opencode, gemini, sarvam }

    /// Where the Settings window keeps the chosen provider.
    public static let defaultsKey = "ore.provider"
    /// Sarvam's DeepSeek V4.1 Flash is the main model. Codex and Gemini remain a Settings choice away.
    public static let defaultKind = Kind.sarvam

    /// ORE_PROVIDER = sarvam (default) | codex | opencode | gemini wins when set. Otherwise the Settings choice applies, then the default.
    /// Unknown values fall back to the default.
    public static func kind(_ environment: [String: String] = ProcessInfo.processInfo.environment,
                            defaults: UserDefaults? = nil) -> Kind {
        if let fromEnvironment = environment["ORE_PROVIDER"], !fromEnvironment.isEmpty {
            return Kind(rawValue: fromEnvironment.lowercased()) ?? defaultKind
        }
        return Kind(rawValue: defaults?.string(forKey: defaultsKey) ?? "") ?? defaultKind
    }

    @MainActor
    public static func make(codex: CodexConfig = .fromEnvironment(),
                            environment: [String: String] = ProcessInfo.processInfo.environment,
                            defaults: UserDefaults? = nil) -> any AgentProvider {
        switch kind(environment, defaults: defaults) {
        case .codex: return CodexAppServer(config: codex)
        case .opencode: return OpenCodeProvider(config: .fromEnvironment(environment))
        case .sarvam:
            return SarvamProvider(config: .fromEnvironment(environment), keyResolver: { SarvamKey.resolve(environment: environment) },
                                  sharing: { SarvamPrivacy.sendScreenshots(environment: environment, defaults: defaults ?? .standard) })
        case .gemini:
            return GeminiProvider(config: .fromEnvironment(environment),
                                  keyResolver: { GeminiKey.resolve(environment: environment) })
        }
    }
}

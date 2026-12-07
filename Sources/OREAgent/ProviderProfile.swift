import Foundation

/// One rule the eval loop learned from recurring failures, with how many runs showed the failure.
public struct LearnedRule: Codable, Equatable {
    public var tag: String
    public var rule: String
    public var evidence: Int
    public init(tag: String, rule: String, evidence: Int) { self.tag = tag; self.rule = rule; self.evidence = evidence }
}

/// How strictly `AgentRepair` fixes references before drawing. Repairs never touch geometry.
public enum RepairStrictness: String, Codable, Equatable {
    case off, lenient, strict
}

/// Per-provider tuning: the knobs the evaluation loop (`ore eval`) turns. Models cannot be fine-tuned from here, so a profile
/// only changes what we send (effort, extra notes, few-shot exemplars) and how we repair references afterwards.
public struct ProviderProfile: Codable, Equatable {
    public static let maxLearned = 6
    public static let maxExemplars = 3

    public var provider: String
    /// Reasoning effort override ("low" | "medium" | "high"); nil keeps `AgentEffort`'s choice.
    public var effort: String?
    /// Hand-written extra prompt lines for this provider.
    public var notes: [String]
    /// How many gold exemplars to add to the prompt (0...3).
    public var exemplarCount: Int
    public var repair: RepairStrictness
    /// Lines written by `ore eval --learn`, strongest evidence first, never more than `maxLearned`.
    public var learned: [LearnedRule]

    public init(provider: String, effort: String? = nil, notes: [String] = [], exemplarCount: Int = 0,
                repair: RepairStrictness = .lenient, learned: [LearnedRule] = []) {
        self.provider = provider; self.effort = effort; self.notes = notes
        self.exemplarCount = min(max(exemplarCount, 0), Self.maxExemplars)
        self.repair = repair
        self.learned = Array(learned.sorted { $0.evidence > $1.evidence }.prefix(Self.maxLearned))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(provider: (try? c.decode(String.self, forKey: .provider)) ?? "unknown",
                  effort: try? c.decodeIfPresent(String.self, forKey: .effort),
                  notes: (try? c.decodeIfPresent([String].self, forKey: .notes)) ?? [],
                  exemplarCount: (try? c.decodeIfPresent(Int.self, forKey: .exemplarCount)) ?? 0,
                  repair: (try? c.decodeIfPresent(RepairStrictness.self, forKey: .repair)) ?? .lenient,
                  learned: (try? c.decodeIfPresent([LearnedRule].self, forKey: .learned)) ?? [])
    }

    private enum Keys: String, CodingKey { case provider, effort, notes, exemplarCount, repair, learned }

    // MARK: files

    /// Where profiles and exemplars live: `ORE_EVAL_DIR`, else `Samples/eval` under the working directory when it exists.
    public static func evalDirectory(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let path = environment["ORE_EVAL_DIR"], !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true) }
        let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Samples/eval", isDirectory: true)
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }

    public static func fileURL(provider: String, in directory: URL) -> URL {
        directory.appendingPathComponent("profiles", isDirectory: true).appendingPathComponent(safeName(provider) + ".json")
    }

    static func safeName(_ provider: String) -> String {
        String(provider.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }

    /// The profile file for `provider`, or a plain default profile (no exemplars, lenient repair) when there is none.
    public static func load(provider: String, directory: URL?) -> ProviderProfile {
        let name = provider.lowercased()
        guard let directory, let data = try? Data(contentsOf: fileURL(provider: name, in: directory)),
              var profile = try? JSONDecoder().decode(ProviderProfile.self, from: data) else { return ProviderProfile(provider: name) }
        profile.provider = name
        return profile
    }

    public func save(to directory: URL) throws {
        let file = Self.fileURL(provider: provider, in: directory)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    // MARK: the one hook

    /// Set by the evaluation runner (or a test) to force a profile.
    public static var override: ProviderProfile?

    /// The profile of the provider chosen by `ORE_PROVIDER` (codex by default; "gemini" works as soon as that provider exists).
    public static var current: ProviderProfile {
        if let override { return override }
        let environment = ProcessInfo.processInfo.environment
        let name = AgentProviders.kind(environment, defaults: .standard).rawValue
        return load(provider: name, directory: evalDirectory(environment))
    }
}

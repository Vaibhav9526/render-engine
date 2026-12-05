import Foundation
import Security

/// Where the Gemini key lives. Same order as the ElevenLabs key: the environment variable first, then the macOS Keychain
/// (saved from Settings). The key is only ever sent in the `x-goog-api-key` header and is never logged.
public enum GeminiKey {
    public static let environmentName = "GEMINI_API_KEY"

    public static func clean(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    public static func resolve(environment: [String: String] = ProcessInfo.processInfo.environment,
                               keychain: () -> String? = GeminiKeychain.read) -> String? {
        clean(environment[environmentName]) ?? clean(keychain())
    }

    /// Replaces every occurrence of the key in a message, so an error text can never leak it.
    public static func redact(_ text: String, key: String?) -> String {
        guard let key, !key.isEmpty else { return text }
        return text.replacingOccurrences(of: key, with: "[key]")
    }
}

/// Keychain item service dev.ore.render-engine, account gemini (the ElevenLabs key uses the same service).
public enum GeminiKeychain {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.ore.render-engine",
        kSecAttrAccount as String: "gemini",
    ]

    public static func read() -> String? {
        var query = item
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return GeminiKey.clean(String(data: data, encoding: .utf8))
    }

    public static func write(_ key: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        let update = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if update == errSecItemNotFound {
            var new = item
            new.merge(attributes) { _, current in current }
            let added = SecItemAdd(new as CFDictionary, nil)
            guard added == errSecSuccess else { throw GeminiError.keychain(added) }
        } else if update != errSecSuccess {
            throw GeminiError.keychain(update)
        }
    }

    public static func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GeminiError.keychain(status) }
    }
}

/// The Settings toggle 'Send screenshots to Gemini'. Default OFF: the app cannot tell whether a key is on the free tier,
/// and free-tier prompts may be used by Google to improve its products.
public enum GeminiPrivacy {
    public static let defaultsKey = "ore.gemini.sendScreenshots"

    public static func sendScreenshots(environment: [String: String] = ProcessInfo.processInfo.environment,
                                       defaults: UserDefaults = .standard) -> Bool {
        switch environment["ORE_GEMINI_SEND_IMAGES"] {
        case "1": return true
        case "0": return false
        default: return defaults.bool(forKey: defaultsKey)
        }
    }
}

public struct GeminiConfig {
    public static let defaultBaseURL = "https://generativelanguage.googleapis.com/v1beta"
    /// Fast Flash-tier default with vision, and the strongest tier. See docs/providers.md.
    public static let fastModel = "gemini-4-hydrogen"
    public static let strongModel = "gemini-4-carbon"

    public var apiKey: String?
    public var model: String
    public var baseURL: String
    public var timeout: TimeInterval
    public var sendScreenshots: Bool

    public init(apiKey: String? = nil, model: String = GeminiConfig.fastModel, baseURL: String = GeminiConfig.defaultBaseURL,
                timeout: TimeInterval = 90, sendScreenshots: Bool = false) {
        self.apiKey = apiKey; self.model = model; self.baseURL = baseURL; self.timeout = timeout
        self.sendScreenshots = sendScreenshots
    }

    /// `flash` and `pro` are aliases for the two tiers; anything else is used as the model id.
    public static func resolveModel(_ name: String) -> String {
        switch name.lowercased() {
        case "", "flash", "fast": return fastModel
        case "pro", "strong": return strongModel
        default: return name
        }
    }

    public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment,
                                       defaults: UserDefaults = .standard) -> GeminiConfig {
        GeminiConfig(apiKey: nil, model: resolveModel(environment["ORE_GEMINI_MODEL"] ?? ""),
                     baseURL: environment["ORE_GEMINI_BASE_URL"] ?? defaultBaseURL,
                     sendScreenshots: GeminiPrivacy.sendScreenshots(environment: environment, defaults: defaults))
    }

    /// Only letters, digits, dot, dash and underscore: a model id never changes the URL path.
    public var modelIsSafe: Bool {
        !model.isEmpty && model.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 46 || $0 == 45 || $0 == 95 }
    }
}

/// The per-question reasoning budget, from the same AgentEffort ("low", "medium", ...) the Codex path uses.
public enum GeminiThinking {
    /// Gemini 3 and later take a thinkingLevel; 2.5 takes a token thinkingBudget. Thoughts are never returned (no includeThoughts).
    public static func config(model: String, effort: String?) -> [String: Any] {
        let level = (effort ?? "low").lowercased()
        let name: String, budget: Int
        switch level {
        // Measured with a real key: a 3D bicycle answer took 55 s to start at MEDIUM thinking and 4.5 s at LOW. The first
        // spoken sentence must not wait for reasoning, so each ORE level maps one step lower than the name suggests.
        case "xhigh": name = "HIGH"; budget = 8192
        case "high": name = "MEDIUM"; budget = 2048
        default: name = "LOW"; budget = 512
        }
        return model.contains("2.5") ? ["thinkingBudget": budget] : ["thinkingLevel": name]
    }
}

import Foundation
import OREVoice
import Security

/// One cached result per process, including absence and failed reads.
@MainActor
public final class CredentialCache {
    public static let shared = CredentialCache(read: Keychain.read, write: Keychain.write, remove: Keychain.remove)

    private let read: () -> String?
    private let write: (String) throws -> Void
    private let remove: () throws -> Void
    private var loaded = false
    private var key: String?

    public init(read: @escaping () -> String?, write: @escaping (String) throws -> Void, remove: @escaping () throws -> Void) {
        self.read = read
        self.write = write
        self.remove = remove
    }

    public var savedKey: String? {
        if !loaded {
            loaded = true
            key = Self.entry(read())
        }
        return key
    }

    public func save(_ value: String) throws {
        guard let value = Self.entry(value) else { throw CredentialError.empty }
        try write(value)
        loaded = true
        key = value
    }

    public func clear() throws {
        try remove()
        loaded = true
        key = nil
    }

    public func config(environment: [String: String] = ProcessInfo.processInfo.environment) -> ElevenLabsConfig? {
        if let override = ElevenLabsConfig.fromEnvironment(environment) { return override }
        guard let savedKey else { return nil }
        var config = ElevenLabsConfig(apiKey: savedKey)
        if let voice = Self.entry(environment["ELEVENLABS_VOICE_ID"]) { config.voiceID = voice }
        if let model = Self.entry(environment["ELEVENLABS_MODEL_ID"]) { config.modelID = model }
        return config
    }

    public static func entry(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

private enum CredentialError: LocalizedError {
    case empty
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .empty: return "Enter an ElevenLabs API key."
        case .keychain(let code): return "The Keychain operation failed (\(code))."
        }
    }
}

private enum Keychain {
    // Keep the v1 service and account so existing settings carry over.
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.ore.render-engine",
        kSecAttrAccount as String: "ELEVENLABS_API_KEY",
    ]

    static func read() -> String? {
        var query = item
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String) throws {
        let data = Data(value.utf8)
        let update = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecItemNotFound {
            var newItem = item
            newItem[kSecValueData as String] = data
            let result = SecItemAdd(newItem as CFDictionary, nil)
            guard result == errSecSuccess else { throw CredentialError.keychain(result) }
        } else if update != errSecSuccess {
            throw CredentialError.keychain(update)
        }
    }

    static func remove() throws {
        let result = SecItemDelete(item as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw CredentialError.keychain(result) }
    }
}

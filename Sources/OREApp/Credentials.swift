import Foundation
import OREVoice
import Security

public enum VoiceChoice: String, CaseIterable, Identifiable {
    case remi = "Remi", rachel = "Rachel", custom = "Custom"
    public var id: Self { self }
    public static let rachelID = "21m00Tcm4TlvDq8ikWAM"

    public init(voiceID: String) {
        switch voiceID {
        case ElevenLabsConfig.defaultVoiceID: self = .remi
        case Self.rachelID: self = .rachel
        default: self = .custom
        }
    }

    public func voiceID(custom: String) -> String? {
        switch self {
        case .remi: return ElevenLabsConfig.defaultVoiceID
        case .rachel: return Self.rachelID
        case .custom: return Self.normalizedID(custom)
        }
    }

    static func normalizedID(_ value: String?) -> String? {
        guard let id = value?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
              id.utf8.allSatisfy({
                  (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
              }) else { return nil }
        return id
    }
}

public struct VoiceCredential: Equatable {
    public let key: String?
    public let voiceID: String

    public init(key: String?, voiceID: String = ElevenLabsConfig.defaultVoiceID) {
        self.key = key
        self.voiceID = voiceID
    }
}

/// One cached result per process, including absence and failed reads.
@MainActor
public final class CredentialCache {
    public static let shared = CredentialCache(read: Keychain.read, write: Keychain.write, remove: Keychain.remove)

    private let read: () -> VoiceCredential?
    private let write: (VoiceCredential) throws -> Void
    private let remove: () throws -> Void
    private var loaded = false
    private var cached = VoiceCredential(key: nil)

    public init(read: @escaping () -> VoiceCredential?, write: @escaping (VoiceCredential) throws -> Void, remove: @escaping () throws -> Void) {
        self.read = read
        self.write = write
        self.remove = remove
    }

    public var saved: VoiceCredential {
        if !loaded {
            loaded = true
            if let stored = read() {
                cached = VoiceCredential(key: Self.entry(stored.key),
                                         voiceID: VoiceChoice.normalizedID(stored.voiceID) ?? ElevenLabsConfig.defaultVoiceID)
            }
        }
        return cached
    }

    public var savedKey: String? { saved.key }

    public func save(_ value: String, voiceID: String? = nil) throws {
        guard let voiceID = VoiceChoice.normalizedID(voiceID ?? saved.voiceID) else { throw CredentialError.invalidVoice }
        let key = Self.entry(value) ?? saved.key
        try store(VoiceCredential(key: key, voiceID: voiceID))
    }

    public func clear() throws {
        let voiceID = saved.voiceID
        if voiceID == ElevenLabsConfig.defaultVoiceID {
            try remove()
            cached = VoiceCredential(key: nil)
        } else {
            try store(VoiceCredential(key: nil, voiceID: voiceID))
        }
    }

    public func config(environment: [String: String] = ProcessInfo.processInfo.environment) -> ElevenLabsConfig? {
        guard let key = Self.entry(environment["ELEVENLABS_API_KEY"]) ?? saved.key else { return nil }
        let voiceID = VoiceChoice.normalizedID(environment["ELEVENLABS_VOICE_ID"]) ?? saved.voiceID
        var config = ElevenLabsConfig(apiKey: key, voiceID: voiceID)
        if let model = Self.entry(environment["ELEVENLABS_MODEL_ID"]) { config.modelID = model }
        return config
    }

    private func store(_ value: VoiceCredential) throws {
        try write(value)
        cached = value
        loaded = true
    }

    public static func entry(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

private enum CredentialError: LocalizedError {
    case invalidVoice
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidVoice: return "Enter a voice ID containing only letters, numbers, dashes or underscores."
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

    static func read() -> VoiceCredential? {
        var query = item
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let record = result as? [String: Any] else { return nil }
        let key = (record[kSecValueData as String] as? Data).flatMap { String(data: $0, encoding: .utf8) }
        // Older installations store only the password bytes. Keep those bytes unchanged and store voice as metadata.
        let voice = (record[kSecAttrGeneric as String] as? Data).flatMap { String(data: $0, encoding: .utf8) }
        return VoiceCredential(key: key, voiceID: voice ?? ElevenLabsConfig.defaultVoiceID)
    }

    static func write(_ value: VoiceCredential) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: Data((value.key ?? "").utf8),
            kSecAttrGeneric as String: Data(value.voiceID.utf8),
        ]
        let update = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if update == errSecItemNotFound {
            var newItem = item
            newItem.merge(attributes) { _, current in current }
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

import Foundation
import Security

/// Secrets live in the macOS Keychain, never in a file or the repository.
public enum KeyStore {
    public static var service = "dev.ore.render-engine"

    public static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func write(_ value: String, account: String) throws {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        let data = Data(value.utf8)
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            let s = SecItemAdd(add as CFDictionary, nil)
            if s != errSecSuccess { throw EngineError("keychain write failed (\(s))") }
        } else if status != errSecSuccess {
            throw EngineError("keychain update failed (\(status))")
        }
    }

    public static func delete(_ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }

    /// `sk_…abcd`: enough to recognise a key without showing it.
    public static func masked(_ key: String) -> String {
        key.count <= 8 ? String(repeating: "•", count: key.count) : "\(key.prefix(3))••••••\(key.suffix(4))"
    }
}

public extension ElevenLabsConfig {
    static let keyAccount = "ELEVENLABS_API_KEY"
    static let voiceAccount = "ELEVENLABS_VOICE_ID"

    /// Environment variables win (CI, one-off runs); otherwise the Keychain entry saved by the Settings panel.
    static func load(_ env: [String: String] = ProcessInfo.processInfo.environment) -> ElevenLabsConfig? {
        if let c = fromEnvironment(env) { return c }
        guard let key = KeyStore.read(keyAccount), !key.isEmpty else { return nil }
        var c = ElevenLabsConfig(apiKey: key)
        if let v = KeyStore.read(voiceAccount), !v.isEmpty { c.voiceID = v }
        return c
    }

    /// Ask ElevenLabs whether the key is accepted (GET /v1/user). Returns nil if the check could not run.
    static func validate(key: String) async -> Bool? {
        var req = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/user")!)
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        req.timeoutInterval = 10
        guard let (_, resp) = try? await URLSession.shared.data(for: req), let http = resp as? HTTPURLResponse else { return nil }
        return http.statusCode == 200 ? true : (http.statusCode == 401 || http.statusCode == 403 ? false : nil)
    }
}

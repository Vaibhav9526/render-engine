import Foundation

/// API keys live in one private file, `~/.config/ore/keys.json` (mode 0600, folder 0700), not in the macOS Keychain. The Keychain
/// asked for the login password every time a rebuilt development binary read an item; a file readable only by this user does not.
/// Keys can still come from environment variables, which win. Nothing here prints or logs a key.
public enum LocalKeys {
    /// `ORE_KEYS_FILE` overrides the location (tests).
    public static func fileURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let path = environment["ORE_KEYS_FILE"], !path.isEmpty { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/ore/keys.json")
    }

    private static func load(_ url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return object
    }

    public static func read(_ account: String, file: URL = fileURL()) -> String? {
        guard let value = load(file)[account]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    public static func write(_ account: String, _ value: String, file: URL = fileURL()) throws {
        var all = load(file)
        all[account] = value
        try save(all, to: file)
    }

    public static func remove(_ account: String, file: URL = fileURL()) throws {
        var all = load(file)
        all.removeValue(forKey: account)
        try save(all, to: file)
    }

    private static func save(_ all: [String: String], to file: URL) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

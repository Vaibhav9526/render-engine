import Foundation
import Security

/// Sarvam Token Factory: open-weight models behind an OpenAI-compatible `POST /v2/chat/completions`. ORE uses DeepSeek V4.1 Flash,
/// in its cheap base deployment (₹14 in / ₹55 out per million tokens, about 80 output tokens a second). The "interactive"
/// deployment (`deepseekv4.1-flash-1017-interactive`, over 200 tokens a second, ₹25 / ₹105) is one ORE_SARVAM_MODEL away.
/// https://docs.sarvam.ai/api/token-factory/models
public enum SarvamError: Error, LocalizedError, Equatable {
    case missingKey
    case badKey
    case rateLimited(String)
    case badRequest(String)
    case server(Int)
    case network(String)
    case timeout(Int)
    case noText
    case emptyByLength
    case keychain(Int32)

    public var errorDescription: String? {
        switch self {
        case .missingKey: return "No Sarvam key: set SARVAM_API_KEY or store it in the Keychain (account sarvam)."
        case .badKey: return "Sarvam rejected the API key (bad, expired or missing)."
        case .rateLimited(let d): return "Sarvam rate limit reached (429). Try again shortly. \(d)"
        case .badRequest(let d): return "Sarvam rejected the request (400). \(d)"
        case .server(let code): return "Sarvam had a server problem (HTTP \(code)). Try again."
        case .network(let d): return "Could not reach Sarvam: \(d)"
        case .timeout(let s): return "Sarvam produced no answer within \(s) s."
        case .noText: return "Sarvam returned no text."
        case .emptyByLength: return "Sarvam spent the whole token budget thinking. Lower the reasoning effort."
        case .keychain(let code): return "The Keychain operation failed (\(code))."
        }
    }

    public static func from(status: Int, body: Data, key: String?) -> SarvamError {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let error = object?["error"] as? [String: Any]
        var message = (error?["message"] as? String) ?? String(decoding: body.prefix(300), as: UTF8.self)
        if let key, !key.isEmpty { message = message.replacingOccurrences(of: key, with: "[key]") }
        message = String(message.replacingOccurrences(of: "\n", with: " ").prefix(240))
        switch status {
        case 401, 403: return .badKey
        case 429: return .rateLimited(message)
        case 400, 404, 413, 422: return .badRequest(message)
        default: return status >= 500 ? .server(status) : .badRequest(message)
        }
    }
}

public enum SarvamKey {
    public static let environmentName = "SARVAM_API_KEY"

    public static func clean(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    public static func resolve(environment: [String: String] = ProcessInfo.processInfo.environment,
                               keychain: () -> String? = SarvamKeychain.read) -> String? {
        clean(environment[environmentName]) ?? clean(keychain())
    }
}

/// Keychain item service dev.ore.render-engine, account sarvam.
public enum SarvamKeychain {
    public static func read() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.ore.render-engine",
                                    kSecAttrAccount as String: "sarvam", kSecMatchLimit as String: kSecMatchLimitOne,
                                    kSecReturnData as String: true]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return SarvamKey.clean(String(data: data, encoding: .utf8))
    }

    private static let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.ore.render-engine",
                                              kSecAttrAccount as String: "sarvam"]

    public static func write(_ key: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        let update = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if update == errSecItemNotFound {
            var new = item
            new.merge(attributes) { _, current in current }
            let added = SecItemAdd(new as CFDictionary, nil)
            guard added == errSecSuccess else { throw SarvamError.keychain(added) }
        } else if update != errSecSuccess {
            throw SarvamError.keychain(update)
        }
    }

    public static func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SarvamError.keychain(status) }
    }
}

/// 'Send screenshots to Sarvam': default OFF, like Gemini. A screenshot can show anything on the desktop; the person turns this on.
public enum SarvamPrivacy {
    public static let defaultsKey = "ore.sarvam.sendScreenshots"

    public static func sendScreenshots(environment: [String: String] = ProcessInfo.processInfo.environment,
                                       defaults: UserDefaults = .standard) -> Bool {
        switch environment["ORE_SARVAM_SEND_IMAGES"] {
        case "1": return true
        case "0": return false
        default: return defaults.bool(forKey: defaultsKey)
        }
    }
}

public struct SarvamConfig {
    public static let defaultBaseURL = "https://api.sarvam.ai/v2"
    /// The cheap base deployment of DeepSeek V4.1 Flash. `deepseekv4.1-flash-1017-interactive` is faster and costs more.
    public static let defaultModel = "deepseekv4.1-flash-1017"
    public var model = defaultModel
    public var baseURL = defaultBaseURL
    public var sendScreenshots = false
    public var timeout: TimeInterval = 120
    public var maxTokens = 16_000

    public init() {}

    public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment,
                                       defaults: UserDefaults = .standard) -> SarvamConfig {
        var config = SarvamConfig()
        if let model = environment["ORE_SARVAM_MODEL"], !model.isEmpty { config.model = model }
        if let base = environment["ORE_SARVAM_BASE_URL"], !base.isEmpty { config.baseURL = base }
        config.sendScreenshots = SarvamPrivacy.sendScreenshots(environment: environment, defaults: defaults)
        return config
    }

    /// ORE effort to Sarvam's `reasoning_effort` (none, low, high, max). Thinking tokens are billed as output and slow the first
    /// word, so the cheap default turns thinking off and only a high effort asks for it.
    public static func reasoningEffort(_ effort: String?) -> String {
        switch (effort ?? "").lowercased() {
        case "xhigh": return "high"
        case "high": return "low"
        default: return "none"
        }
    }
}

public enum SarvamRequest {
    /// The streaming chat request. Images go inline as base64 data URIs (remote URLs are rejected by the API).
    public static func stream(config: SarvamConfig, key: String, instructions: String, prompt: String,
                              images: [GeminiImage], effort: String?) throws -> URLRequest {
        guard let url = URL(string: config.baseURL + "/chat/completions") else { throw SarvamError.badRequest("bad base URL") }
        var content: [[String: Any]] = [["type": "text", "text": prompt]]
        for image in images {
            content.append(["type": "image_url", "image_url": ["url": "data:\(image.mimeType);base64,\(image.data.base64EncodedString())"]])
        }
        let body: [String: Any] = [
            "model": config.model,
            "messages": [["role": "system", "content": instructions],
                         ["role": "user", "content": images.isEmpty ? prompt as Any : content as Any]],
            "stream": true,
            "max_tokens": config.maxTokens,
            "reasoning_effort": SarvamConfig.reasoningEffort(effort),
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "api-subscription-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

/// One server-sent line in, answer text out. Reasoning deltas (`reasoning_content`) are ignored: only `content` is the answer.
public struct SarvamSSEParser {
    public enum Event: Equatable { case text(String), finish(String), done }
    public init() {}

    public mutating func feed(line: String) -> [Event] {
        guard line.hasPrefix("data:") else { return [] }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return [.done] }
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (object["choices"] as? [[String: Any]])?.first else { return [] }
        var events: [Event] = []
        if let delta = choice["delta"] as? [String: Any], let text = delta["content"] as? String, !text.isEmpty { events.append(.text(text)) }
        if let reason = choice["finish_reason"] as? String { events.append(.finish(reason)) }
        return events
    }
}

@MainActor
public final class SarvamProvider: AgentProvider {
    private let config: SarvamConfig
    private let key: () -> String?
    private let session: URLSession
    private var current: Task<Void, Error>?

    public init(config: SarvamConfig = .fromEnvironment(), keyResolver: @escaping () -> String? = { SarvamKey.resolve() },
                session: URLSession = .shared) {
        self.config = config
        self.key = keyResolver
        self.session = session
    }

    public func stop() { current?.cancel(); current = nil }

    public func ask(instructions: String, prompt: String, attachments: [URL], effort: String?,
                    onText: @escaping (String) -> Void) async throws {
        guard let key = key() else { throw SarvamError.missingKey }
        var images: [GeminiImage] = []
        var note = ""
        if !attachments.isEmpty {
            if config.sendScreenshots {
                images = attachments.prefix(6).compactMap { GeminiImage.prepare(url: $0) }
                for (index, image) in images.enumerated() where image.wasResized {
                    note += "\nImage \(index + 1) was downscaled from \(image.originalWidth) x \(image.originalHeight) to \(image.width) x \(image.height) pixels: give every coordinate in the ORIGINAL pixel size (scale up by \(String(format: "%.3f", Double(image.originalWidth) / Double(max(image.width, 1))))."
                }
            } else {
                FileHandle.standardError.write(Data("sarvam: \(attachments.count) image(s) not sent (Settings > Send screenshots to Sarvam is off)\n".utf8))
                note = "\nNOTE: no image is attached, whatever the text above says. Answer from the question and the conversation only; do not use [POINT] tags or marks that depend on what is on the screen."
            }
        }
        let request = try SarvamRequest.stream(config: config, key: key, instructions: instructions, prompt: prompt + note,
                                               images: images, effort: effort)
        let seconds = config.timeout, session = self.session
        let flag = SarvamTimeoutFlag()
        let work = Task { @MainActor in try await Self.stream(request: request, session: session, key: key, onText: onText) }
        current = work
        let watchdog = Task {
            try await Task.sleep(nanoseconds: UInt64(max(seconds, 0.01) * 1_000_000_000))
            flag.fire(); work.cancel()
        }
        defer { watchdog.cancel(); if current == work { current = nil } }
        do {
            try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        } catch {
            if flag.fired { throw SarvamError.timeout(Int(seconds)) }
            if Task.isCancelled || work.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw error
        }
    }

    private static func stream(request: URLRequest, session: URLSession, key: String,
                               onText: @escaping (String) -> Void) async throws {
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(for: request) }
        catch let error as URLError where error.code != .cancelled { throw SarvamError.network(error.localizedDescription) }
        guard let http = response as? HTTPURLResponse else { throw SarvamError.network("no HTTP response") }
        guard http.statusCode == 200 else {
            var body = Data()
            for try await byte in bytes { body.append(byte); if body.count >= 4096 { break } }
            throw SarvamError.from(status: http.statusCode, body: body, key: key)
        }
        var parser = SarvamSSEParser()
        var gotText = false
        var finish: String?
        for try await line in bytes.lines {
            try Task.checkCancellation()
            for event in parser.feed(line: line) {
                switch event {
                case .text(let text): gotText = true; onText(text)
                case .finish(let reason): finish = reason
                case .done: break
                }
            }
        }
        if !gotText { throw finish == "length" ? SarvamError.emptyByLength : SarvamError.noText }
    }
}

private final class SarvamTimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func fire() { lock.lock(); value = true; lock.unlock() }
    var fired: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

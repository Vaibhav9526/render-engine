import Foundation
import Security

enum ClickyAPIConfiguration {
    enum Route: String {
        case chat
        case tts
        case transcriptionToken = "transcribe-token"
    }

    private static let environment = ProcessInfo.processInfo.environment
    private static let usesDirectMode = environment["CLICKY_DIRECT"] == "1"
    private static let keychainService = "dev.ore.clicky-oss"
    private static let upstreamVoiceID = "kPzsL2i3teMYv0FxEYQ6"

    static let workerURL: URL? = {
        guard !usesDirectMode,
              let value = environment["CLICKY_WORKER_URL"],
              let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              ["https", "http"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { return nil }
        return components.url
    }()

    static func makeRequest(for route: Route) throws -> URLRequest {
        if usesDirectMode {
            return try makeDirectRequest(for: route)
        }

        guard let workerURL else {
            throw ConfigurationError(message: "Set CLICKY_WORKER_URL to your Cloudflare Worker base URL.")
        }
        var request = URLRequest(url: workerURL.appendingPathComponent(route.rawValue))
        request.httpMethod = "POST"
        return request
    }

    static func makeSession(configuration: URLSessionConfiguration) -> URLSession {
        guard usesDirectMode else { return URLSession(configuration: configuration) }
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration, delegate: DirectSessionDelegate(), delegateQueue: nil)
    }

    private static func makeDirectRequest(for route: Route) throws -> URLRequest {
        switch route {
        case .chat:
            var request = try directRequest(
                "https://api.anthropic.com/v1/messages", method: "POST",
                credential: "ANTHROPIC_API_KEY", header: "x-api-key"
            )
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            return request
        case .tts:
            let voiceID = nonempty(environment["ELEVENLABS_VOICE_ID"]) ?? upstreamVoiceID
            guard let endpoint = URL(string: "https://api.elevenlabs.io/v1/text-to-speech") else {
                throw ConfigurationError(message: "Invalid ElevenLabs endpoint.")
            }
            return try directRequest(
                endpoint.appendingPathComponent(voiceID).absoluteString, method: "POST",
                credential: "ELEVENLABS_API_KEY", header: "xi-api-key"
            )
        case .transcriptionToken:
            var request = try directRequest(
                "https://streaming.assemblyai.com/v3/token?expires_in_seconds=480", method: "GET",
                credential: "ASSEMBLYAI_API_KEY", header: "Authorization"
            )
            request.cachePolicy = .reloadIgnoringLocalCacheData
            return request
        }
    }

    private static func directRequest(
        _ endpoint: String, method: String, credential: String, header: String
    ) throws -> URLRequest {
        guard let url = URL(string: endpoint) else {
            throw ConfigurationError(message: "Invalid direct API endpoint.")
        }
        guard let key = nonempty(environment[credential]) ?? keychainValue(for: credential) else {
            throw ConfigurationError(message: "Set \(credential) in the environment or in Keychain service \(keychainService).")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: header)
        return request
    }

    private static func keychainValue(for account: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: account,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecReturnData: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return nonempty(String(data: data, encoding: .utf8))
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private struct ConfigurationError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private final class DirectSessionDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            // The direct endpoints are fixed. Credentials must stay on the original request.
            completionHandler(nil)
        }
    }
}

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum GeminiError: Error, LocalizedError, Equatable {
    case missingKey
    case badKey(String)
    case forbidden(String)
    case modelNotFound(String)
    case badRequest(String)
    case quota(retryAfter: Int?, detail: String)
    case blocked(String)
    case server(Int)
    case network(String)
    case timeout(Int)
    case noText
    case keychain(Int32)

    public var errorDescription: String? {
        switch self {
        case .missingKey: return "No Gemini key: set GEMINI_API_KEY or paste it in Settings."
        case .badKey(let d): return "Gemini rejected the API key (bad or expired key). \(d)"
        case .forbidden(let d): return "Gemini refused the request (403: key not allowed for this model, region or API). \(d)"
        case .modelNotFound(let m): return "Gemini does not know the model \"\(m)\". Check ORE_GEMINI_MODEL."
        case .badRequest(let d): return "Gemini rejected the request (400). \(d)"
        case .quota(let retry, let d):
            return "Gemini quota or rate limit reached (429)." + (retry.map { " Retry in about \($0) s." } ?? " Try again shortly.") + (d.isEmpty ? "" : " \(d)")
        case .blocked(let why): return "Gemini blocked the answer for safety reasons (\(why)). Rephrase the question."
        case .server(let code): return "Gemini had a server problem (HTTP \(code)). Try again."
        case .network(let d): return "Could not reach Gemini: \(d)"
        case .timeout(let s): return "Gemini produced no answer within \(s) s."
        case .noText: return "Gemini returned no text."
        case .keychain(let code): return "The Keychain operation failed (\(code))."
        }
    }

    /// Maps a failed HTTP response to a plain error. The key is redacted from any text taken from the server.
    public static func from(status: Int, body: Data, retryAfterHeader: String?, key: String?, model: String = "") -> GeminiError {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let error = object?["error"] as? [String: Any]
        var message = (error?["message"] as? String) ?? String(decoding: body.prefix(300), as: UTF8.self)
        message = String(GeminiKey.redact(message, key: key).replacingOccurrences(of: "\n", with: " ").prefix(240))
        let statusText = (error?["status"] as? String) ?? ""
        var retry: Int?
        if let header = retryAfterHeader, let value = Double(header.trimmingCharacters(in: .whitespaces)) { retry = Int(value.rounded(.up)) }
        for detail in (error?["details"] as? [[String: Any]]) ?? [] {
            if let delay = detail["retryDelay"] as? String, let value = Double(delay.trimmingCharacters(in: CharacterSet(charactersIn: "s "))) {
                retry = retry ?? Int(value.rounded(.up))
            }
        }
        let lower = message.lowercased()
        switch status {
        case 400:
            if lower.contains("api key") || statusText == "API_KEY_INVALID" || lower.contains("api_key_invalid") { return .badKey("") }
            return .badRequest(message)
        case 401: return .badKey("")
        case 403:
            if lower.contains("api key") || lower.contains("permission_denied") && lower.contains("key") { return .badKey("") }
            return .forbidden(message)
        case 404: return .modelNotFound(model)
        case 429: return .quota(retryAfter: retry, detail: message)
        case 500...599: return .server(status)
        default: return .badRequest("HTTP \(status): \(message)")
        }
    }
}

// MARK: - SSE

public enum GeminiStreamEvent: Equatable {
    case text(String)
    case finish(String)
    case blocked(String)
    case failure(String)
}

/// Reads `streamGenerateContent?alt=sse`. Feed it whatever bytes arrive, in any split: it buffers partial lines and
/// dispatches an event at a blank line, or at once when the data line already holds a complete JSON object.
public struct GeminiSSEParser {
    private var buffer = Data()
    private var pending = ""

    public init() {}

    public mutating func feed(_ data: Data) -> [GeminiStreamEvent] {
        buffer.append(data)
        var events: [GeminiStreamEvent] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            var line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if line.last == 0x0D { line = line.dropLast() }
            events += handle(line: String(decoding: line, as: UTF8.self))
        }
        return events
    }

    public mutating func finish() -> [GeminiStreamEvent] {
        var events: [GeminiStreamEvent] = []
        if !buffer.isEmpty { events += handle(line: String(decoding: buffer, as: UTF8.self)); buffer.removeAll() }
        events += handle(line: "")
        return events
    }

    private mutating func handle(line: String) -> [GeminiStreamEvent] {
        if line.isEmpty {
            guard !pending.isEmpty else { return [] }
            defer { pending = "" }
            return Self.events(from: pending)
        }
        guard line.hasPrefix("data:") else { return [] }
        var value = String(line.dropFirst(5))
        if value.hasPrefix(" ") { value.removeFirst() }
        pending += (pending.isEmpty ? "" : "\n") + value
        if (try? JSONSerialization.jsonObject(with: Data(pending.utf8))) is [String: Any] {
            defer { pending = "" }
            return Self.events(from: pending)
        }
        return []
    }

    static func events(from json: String) -> [GeminiStreamEvent] {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return [] }
        if let error = object["error"] as? [String: Any] { return [.failure((error["message"] as? String) ?? "unknown error")] }
        var events: [GeminiStreamEvent] = []
        if let block = (object["promptFeedback"] as? [String: Any])?["blockReason"] as? String { events.append(.blocked(block)) }
        for candidate in (object["candidates"] as? [[String: Any]]) ?? [] {
            for part in ((candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? [] {
                if part["thought"] as? Bool == true { continue }
                if let text = part["text"] as? String, !text.isEmpty { events.append(.text(text)) }
            }
            if let reason = candidate["finishReason"] as? String { events.append(.finish(reason)) }
        }
        return events
    }
}

// MARK: - Images

public struct GeminiImage: Equatable {
    public var data: Data
    public var mimeType = "image/jpeg"
    public var originalWidth: Int, originalHeight: Int, width: Int, height: Int
    public var wasResized: Bool { originalWidth != width || originalHeight != height }

    /// Decodes the file, downscales so the long edge is at most `maxEdge`, and re-encodes it as JPEG. Nil when unreadable.
    public static func prepare(url: URL, maxEdge: Int = 1568, quality: Double = 0.8) -> GeminiImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int, let h = properties[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(max(w, h), maxEdge)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return prepare(frame: image, quality: quality, originalWidth: w, originalHeight: h)
    }

    public static func prepare(frame image: CGImage, quality: Double = 0.8, originalWidth: Int? = nil, originalHeight: Int? = nil) -> GeminiImage? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        // JPEG has no alpha: flatten onto white so transparent areas do not turn black.
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let flat = context?.makeImage() ?? image
        CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return GeminiImage(data: out as Data, originalWidth: originalWidth ?? image.width, originalHeight: originalHeight ?? image.height, width: image.width, height: image.height)
    }

    var part: [String: Any] { ["inlineData": ["mimeType": mimeType, "data": data.base64EncodedString()]] }
}

// MARK: - Requests

public enum GeminiRequest {
    static func endpoint(_ config: GeminiConfig, action: String, query: [URLQueryItem] = []) -> URL? {
        guard config.modelIsSafe, var components = URLComponents(string: config.baseURL + "/models/\(config.model):\(action)") else { return nil }
        components.queryItems = query.isEmpty ? nil : query
        return components.url
    }

    /// The key goes in the `x-goog-api-key` header, never in the URL.
    static func make(url: URL, key: String, body: [String: Any]?, timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.timeoutInterval = timeout
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    public static func body(instructions: String, prompt: String, images: [GeminiImage], effort: String?, model: String,
                            tools: [[String: Any]] = [], maxOutputTokens: Int = 8192) -> [String: Any] {
        var parts: [[String: Any]] = images.map(\.part)
        parts.append(["text": prompt])
        var body: [String: Any] = [
            "systemInstruction": ["parts": [["text": instructions]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": ["maxOutputTokens": maxOutputTokens, "thinkingConfig": GeminiThinking.config(model: model, effort: effort)],
        ]
        if !tools.isEmpty { body["tools"] = tools }
        return body
    }

    public static func stream(config: GeminiConfig, key: String, instructions: String, prompt: String, images: [GeminiImage],
                              effort: String?) throws -> URLRequest {
        guard let url = endpoint(config, action: "streamGenerateContent", query: [URLQueryItem(name: "alt", value: "sse")]) else {
            throw GeminiError.badRequest("invalid model id")
        }
        let payload = body(instructions: instructions, prompt: prompt, images: images, effort: effort, model: config.model)
        return try make(url: url, key: key, body: payload, timeout: min(config.timeout, 60))
    }
}

// MARK: - Provider

/// Streams a Gemini answer (generateContent, `alt=sse`) as text deltas to `onText`, exactly like the Codex path, so the say-first
/// narration starts while the model is still writing. The system instruction is the ORE prompt; the screenshot and crop are inline
/// JPEG parts, sent only when "Send screenshots to Gemini" is on.
@MainActor
public final class GeminiProvider: AgentProvider, ReferenceResearching {
    public var config: GeminiConfig
    private let session: URLSession
    private let keyResolver: () -> String?
    private var current: Task<Void, Error>?

    public init(config: GeminiConfig = .fromEnvironment(), session: URLSession = .shared,
                keyResolver: @escaping () -> String? = { GeminiKey.resolve() }) {
        self.config = config; self.session = session; self.keyResolver = keyResolver
    }

    func key() -> String? { GeminiKey.clean(config.apiKey) ?? keyResolver() }

    public func stop() { current?.cancel(); current = nil }

    public func ask(instructions: String, prompt: String, attachments: [URL], effort: String?,
                    onText: @escaping (String) -> Void) async throws {
        guard let key = key() else { throw GeminiError.missingKey }
        var images: [GeminiImage] = []
        var note = ""
        if !attachments.isEmpty {
            if config.sendScreenshots {
                images = attachments.prefix(6).compactMap { GeminiImage.prepare(url: $0) }
                for (index, image) in images.enumerated() where image.wasResized {
                    note += "\nImage \(index + 1) was downscaled from \(image.originalWidth) x \(image.originalHeight) to \(image.width) x \(image.height) pixels: give every coordinate in the ORIGINAL pixel size (scale up by \(String(format: "%.3f", Double(image.originalWidth) / Double(max(image.width, 1))))."
                }
            } else {
                FileHandle.standardError.write(Data("gemini: \(attachments.count) image(s) not sent (Settings > Send screenshots to Gemini is off)\n".utf8))
                note = "\nNOTE: no image is attached, whatever the text above says. Answer from the question and the conversation only; do not use [POINT] tags or marks that depend on what is on the screen."
            }
        }
        let request = try GeminiRequest.stream(config: config, key: key, instructions: instructions, prompt: prompt + note,
                                               images: images, effort: effort)
        let model = config.model, seconds = config.timeout, session = self.session
        let flag = TimeoutFlag()
        let work = Task { @MainActor in
            try await Self.stream(request: request, session: session, key: key, model: model, onText: onText)
        }
        current = work
        let watchdog = Task {
            try await Task.sleep(nanoseconds: UInt64(max(seconds, 0.01) * 1_000_000_000))
            flag.fire(); work.cancel()
        }
        defer { watchdog.cancel(); if current == work { current = nil } }
        do {
            try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        } catch {
            if flag.fired { throw GeminiError.timeout(Int(seconds)) }
            if Task.isCancelled || work.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw error
        }
    }

    private static func stream(request: URLRequest, session: URLSession, key: String, model: String,
                               onText: @escaping (String) -> Void) async throws {
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(for: request) }
        catch let error as URLError where error.code != .cancelled {
            throw GeminiError.network(GeminiKey.redact(error.localizedDescription, key: key))
        }
        guard let http = response as? HTTPURLResponse else { throw GeminiError.network("no HTTP response") }
        guard http.statusCode == 200 else {
            var body = Data()
            for try await byte in bytes { body.append(byte); if body.count >= 4096 { break } }
            throw GeminiError.from(status: http.statusCode, body: body, retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After"),
                                   key: key, model: model)
        }
        var parser = GeminiSSEParser()
        var line = Data()
        var gotText = false
        var blocked: String?
        var finish: String?
        func handle(_ events: [GeminiStreamEvent]) throws {
            for event in events {
                switch event {
                case .text(let text): gotText = true; onText(text)
                case .finish(let reason): finish = reason
                case .blocked(let reason): blocked = reason
                case .failure(let message): throw GeminiError.badRequest(GeminiKey.redact(message, key: key))
                }
            }
        }
        do {
            for try await byte in bytes {
                line.append(byte)
                if byte == 0x0A { try handle(parser.feed(line)); line.removeAll(keepingCapacity: true) }
            }
        } catch let error as URLError where error.code != .cancelled {
            throw GeminiError.network(GeminiKey.redact(error.localizedDescription, key: key))
        }
        if !line.isEmpty { try handle(parser.feed(line)) }
        try handle(parser.finish())
        if let blocked, !gotText { throw GeminiError.blocked(blocked) }
        if !gotText {
            if let finish, ["SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII", "RECITATION", "IMAGE_SAFETY"].contains(finish) {
                throw GeminiError.blocked(finish)
            }
            throw GeminiError.noText
        }
    }

    /// Settings > Test: calls the models endpoint with the key. Returns a plain sentence for the user.
    public static func testKey(_ key: String, baseURL: String = GeminiConfig.defaultBaseURL, session: URLSession = .shared) async -> String {
        guard var components = URLComponents(string: baseURL + "/models") else { return "Invalid base URL." }
        components.queryItems = [URLQueryItem(name: "pageSize", value: "1")]
        guard let url = components.url, let request = try? GeminiRequest.make(url: url, key: key, body: nil, timeout: 10) else { return "Invalid request." }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return "No HTTP response." }
            if http.statusCode == 200 { return "The key works (Gemini models endpoint answered)." }
            return GeminiError.from(status: http.statusCode, body: data, retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After"), key: key)
                .localizedDescription
        } catch { return GeminiError.network(GeminiKey.redact(error.localizedDescription, key: key)).localizedDescription }
    }

    // MARK: research

    public func research(question: String, images: [URL], budget: TimeInterval) async -> ReferenceStructure? {
        guard let key = key(), config.modelIsSafe,
              let url = GeminiRequest.endpoint(config, action: "generateContent") else { return nil }
        let prepared = images.prefix(ReferenceResearch.maxImages).compactMap { GeminiImage.prepare(url: $0, maxEdge: 1024) }
        let body = GeminiRequest.body(instructions: ReferenceResearch.instructions, prompt: ReferenceResearch.prompt(question: question),
                                      images: prepared, effort: "low", model: config.model,
                                      tools: [["google_search": [String: Any]()]], maxOutputTokens: 2048)
        guard let request = try? GeminiRequest.make(url: url, key: key, body: body, timeout: budget) else { return nil }
        let session = self.session
        let fetch = Task { () -> ReferenceStructure? in
            guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count <= 256 * 1024 else { return nil }
            return ReferenceResearch.parse(response: data)
        }
        let timer = Task { try await Task.sleep(nanoseconds: UInt64(budget * 1_000_000_000)); fetch.cancel() }
        defer { timer.cancel() }
        return await withTaskCancellationHandler { await fetch.value } onCancel: { fetch.cancel() }
    }
}

private final class TimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func fire() { lock.lock(); value = true; lock.unlock() }
    var fired: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

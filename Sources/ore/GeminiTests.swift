import AppKit
import Foundation
import ImageIO
import OREAgent
import OREApp
import OREScene
import UniformTypeIdentifiers

/// A loopback stand-in for the Gemini REST API: URLProtocol answers with canned status, headers and body chunks.
final class GeminiStub: URLProtocol {
    struct Reply { var status = 200; var headers: [String: String] = [:]; var chunks: [Data] = []; var hang = false }
    nonisolated(unsafe) static var reply = Reply()
    nonisolated(unsafe) static var requests: [(url: URL, headers: [String: String], body: Data)] = []
    private static let lock = NSLock()

    static func session(_ reply: Reply) -> URLSession {
        lock.lock(); self.reply = reply; requests = []; lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GeminiStub.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; body.append(buffer, count: n) }
            stream.close()
        }
        Self.lock.lock()
        Self.requests.append((request.url!, request.allHTTPHeaderFields ?? [:], body))
        let reply = Self.reply
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        DispatchQueue.global().async { [self] in
            for chunk in reply.chunks { client?.urlProtocol(self, didLoad: chunk); Thread.sleep(forTimeInterval: 0.005) }
            if !reply.hang { client?.urlProtocolDidFinishLoading(self) }
        }
    }

    override func stopLoading() {}
}

@MainActor
final class ScriptedProvider: AgentProvider, ReferenceResearching {
    var answers: [String]
    var structure: ReferenceStructure?
    private(set) var prompts: [String] = []
    private(set) var researched = 0
    init(answers: [String], structure: ReferenceStructure? = nil) { self.answers = answers; self.structure = structure }
    func ask(instructions: String, prompt: String, attachments: [URL], effort: String?, onText: @escaping (String) -> Void) async throws {
        prompts.append(prompt)
        onText(answers.isEmpty ? "" : answers.removeFirst())
    }
    func research(question: String, images: [URL], budget: TimeInterval) async -> ReferenceStructure? { researched += 1; return structure }
}

private func sse(_ text: String, finish: String? = nil) -> String {
    var candidate = "\"content\":{\"role\":\"model\",\"parts\":[{\"text\":\(String(data: try! JSONSerialization.data(withJSONObject: [text], options: []), encoding: .utf8)!.dropFirst().dropLast())}]}"
    if let finish { candidate += ",\"finishReason\":\"\(finish)\"" }
    return "data: {\"candidates\":[{\(candidate)}]}\r\n\r\n"
}

@MainActor
func geminiTests() {
    let secret = "AIzaSyFAKE-test-key-0123456789"
    func provider(_ session: URLSession, send: Bool = false, timeout: TimeInterval = 10, model: String = GeminiConfig.fastModel) -> GeminiProvider {
        GeminiProvider(config: GeminiConfig(apiKey: secret, model: model, baseURL: "http://127.0.0.1:9/v1beta", timeout: timeout, sendScreenshots: send),
                       session: session, keyResolver: { nil })
    }
    func ask(_ p: GeminiProvider, attachments: [URL] = [], effort: String? = "low") -> (text: String, error: Error?, seconds: Double)? {
        runBlocking {
            var text = "", failure: Error?
            let start = Date()
            do { try await p.ask(instructions: "SYS", prompt: "hello", attachments: attachments, effort: effort) { text += $0 } } catch { failure = error }
            return (text, failure, Date().timeIntervalSince(start))
        }
    }

    // SSE parsing: split at every byte position, CRLF, a comment line, a thought part, and a last event without a blank line.
    let wire = ": ping\r\n" + sse("Hello ") + "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"hidden\",\"thought\":true},{\"text\":\"wor\"}]}}]}\n\n"
        + "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ld\"}]},\"finishReason\":\"STOP\"}]}"
    let bytes = Array(wire.utf8)
    var splitOK = true
    for cut in stride(from: 1, to: bytes.count, by: 7) {
        var parser = GeminiSSEParser()
        var events = parser.feed(Data(bytes[..<cut])) + parser.feed(Data(bytes[cut...])) + parser.finish()
        var text = ""
        for case let .text(t) in events { text += t }
        events.removeAll()
        if text != "Hello world" { splitOK = false }
    }
    check("gemini SSE: text deltas survive every chunk boundary, CRLF, comments, thought parts and a missing final blank line", splitOK)
    var one = GeminiSSEParser()
    let oneEvents = one.feed(Data(sse("x", finish: "STOP").utf8))
    check("gemini SSE: an event is emitted as soon as its data line is complete, with the finish reason",
          oneEvents == [.text("x"), .finish("STOP")])
    var bad = GeminiSSEParser()
    check("gemini SSE: blocked prompts and in-stream errors become events",
          bad.feed(Data("data: {\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}\n\n".utf8)) == [.blocked("SAFETY")]
          && bad.feed(Data("data: {\"error\":{\"message\":\"boom\"}}\n\n".utf8)) == [.failure("boom")])

    // Streaming through the fake server.
    let payload = Data((sse("A lever ") + sse("pivots.", finish: "STOP")).utf8)
    let split = [payload.prefix(23), payload.dropFirst(23).prefix(40), payload.dropFirst(63)].map { Data($0) }
    let okSession = GeminiStub.session(.init(chunks: split))
    let good = ask(provider(okSession))
    check("gemini: streamed deltas reach onText in order", good?.text == "A lever pivots." && good?.error == nil)
    let sent = GeminiStub.requests.first
    let urlText = sent?.url.absoluteString ?? ""
    check("gemini: POST to models/<model>:streamGenerateContent?alt=sse",
          urlText.contains("/models/gemini-4-hydrogen:streamGenerateContent") && urlText.contains("alt=sse"))
    check("gemini: the key is in the x-goog-api-key header and never in the URL",
          sent?.headers["x-goog-api-key"] == secret && !urlText.contains(secret) && !urlText.contains("key="))
    let body = (try? JSONSerialization.jsonObject(with: sent?.body ?? Data())) as? [String: Any]
    let sysText = (((body?["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]])?.first?["text"]) as? String
    let content = ((body?["contents"] as? [[String: Any]])?.first)
    let userParts = content?["parts"] as? [[String: Any]]
    let thinking = ((body?["generationConfig"] as? [String: Any])?["thinkingConfig"]) as? [String: Any]
    check("gemini: request carries the system instruction, one user turn and a thinking level",
          sysText == "SYS" && content?["role"] as? String == "user" && userParts?.last?["text"] as? String == "hello" && thinking?["thinkingLevel"] as? String == "LOW")
    check("gemini: effort maps to thinking level (3+/4) or token budget (2.5)",
          GeminiThinking.config(model: "gemini-4-carbon", effort: "medium")["thinkingLevel"] as? String == "LOW"
          && GeminiThinking.config(model: "gemini-4-carbon", effort: "high")["thinkingLevel"] as? String == "MEDIUM"
          && GeminiThinking.config(model: "gemini-4-carbon", effort: "xhigh")["thinkingLevel"] as? String == "HIGH"
          && GeminiThinking.config(model: "gemini-2.5-flash", effort: "high")["thinkingBudget"] as? Int == 2048
          && GeminiThinking.config(model: "x", effort: nil)["thinkingLevel"] as? String == "LOW")

    // Images: only when the toggle is on; downscaled JPEG inline part.
    let png = FileManager.default.temporaryDirectory.appendingPathComponent("ore-gemini-test-\(getpid()).png")
    defer { try? FileManager.default.removeItem(at: png) }
    if let context = CGContext(data: nil, width: 3000, height: 1000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
       let dest = CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil) {
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 3000, height: 1000))
        CGImageDestinationAddImage(dest, context.makeImage()!, nil); CGImageDestinationFinalize(dest)
    }
    let prepared = GeminiImage.prepare(url: png)
    check("gemini image: a large PNG becomes a JPEG with the long edge at most 1568",
          prepared.map { $0.data.starts(with: [0xFF, 0xD8]) && $0.width == 1568 && $0.height == 523 && $0.originalWidth == 3000 && $0.wasResized } == true)
    check("gemini image: an unreadable file is skipped", GeminiImage.prepare(url: URL(fileURLWithPath: "/nonexistent.png")) == nil)
    _ = ask(provider(GeminiStub.session(.init(chunks: [Data(sse("ok", finish: "STOP").utf8)])), send: true), attachments: [png])
    let withImage = (try? JSONSerialization.jsonObject(with: GeminiStub.requests.first?.body ?? Data())) as? [String: Any]
    let imageParts = (((withImage?["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]]) ?? [])
    let inline = imageParts.first?["inlineData"] as? [String: Any]
    check("gemini image: an inlineData part (image/jpeg, base64) comes before the text when screenshots are allowed",
          inline?["mimeType"] as? String == "image/jpeg" && (inline?["data"] as? String).flatMap { Data(base64Encoded: $0) }?.starts(with: [0xFF, 0xD8]) == true
          && imageParts.count == 2 && (imageParts.last?["text"] as? String)?.contains("downscaled") == true)
    _ = ask(provider(GeminiStub.session(.init(chunks: [Data(sse("ok", finish: "STOP").utf8)])), send: false), attachments: [png])
    let noImage = (try? JSONSerialization.jsonObject(with: GeminiStub.requests.first?.body ?? Data())) as? [String: Any]
    let noParts = (((noImage?["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]]) ?? [])
    check("gemini image: with 'Send screenshots to Gemini' off, no image leaves the machine",
          noParts.count == 1 && noParts.first?["inlineData"] == nil && (noParts.first?["text"] as? String)?.contains("no image is attached") == true)
    check("gemini privacy: screenshots default to OFF, env can switch them",
          GeminiPrivacy.sendScreenshots(environment: [:], defaults: UserDefaults(suiteName: "ore-gemini-test-empty")!) == false
          && GeminiPrivacy.sendScreenshots(environment: ["ORE_GEMINI_SEND_IMAGES": "1"], defaults: UserDefaults(suiteName: "ore-gemini-test-empty")!))

    // Errors, each in plain words and none containing the key.
    func failure(_ status: Int, _ body: String, headers: [String: String] = [:], chunks: [String]? = nil) -> GeminiError? {
        let data = Data((chunks?.joined() ?? body).utf8)
        return ask(provider(GeminiStub.session(.init(status: status, headers: headers, chunks: [data]))))?.error as? GeminiError
    }
    let badKey = failure(400, "{\"error\":{\"code\":400,\"message\":\"API key not valid. Please pass a valid API key. \(secret)\",\"status\":\"INVALID_ARGUMENT\"}}")
    check("gemini error: 400 API key not valid names the bad key and leaks nothing",
          { if case .badKey = badKey { return !(badKey?.localizedDescription.contains(secret) ?? true) && badKey!.localizedDescription.contains("API key") }; return false }())
    check("gemini error: 400 other is a bad request with the server's words",
          failure(400, "{\"error\":{\"message\":\"Unknown field foo\"}}") == .badRequest("Unknown field foo"))
    check("gemini error: 403 is a refusal", { if case .forbidden = failure(403, "{\"error\":{\"message\":\"Method not allowed in this region\"}}") { return true }; return false }())
    check("gemini error: 404 names the model", failure(404, "{}") == .modelNotFound("gemini-4-hydrogen"))
    let quota = failure(429, "{\"error\":{\"message\":\"Quota exceeded\",\"status\":\"RESOURCE_EXHAUSTED\",\"details\":[{\"retryDelay\":\"31s\"}]}}")
    check("gemini error: 429 reports the retry delay", { if case .quota(let r, _) = quota { return r == 31 && quota!.localizedDescription.contains("31 s") }; return false }())
    check("gemini error: 429 honours the Retry-After header",
          { if case .quota(let r, _) = failure(429, "{}", headers: ["Retry-After": "12"]) { return r == 12 }; return false }())
    check("gemini error: 503 is a server problem", failure(503, "{}") == .server(503))
    check("gemini error: a blocked prompt is a safety message",
          failure(200, "", chunks: ["data: {\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}\n\n"]) == .blocked("SAFETY"))
    check("gemini error: a SAFETY finish with no text is a safety message",
          failure(200, "", chunks: ["data: {\"candidates\":[{\"finishReason\":\"SAFETY\"}]}\n\n"]) == .blocked("SAFETY"))
    check("gemini error: an empty answer says so", failure(200, "", chunks: ["data: {\"candidates\":[{\"finishReason\":\"STOP\"}]}\n\n"]) == .noText)
    check("gemini error: a missing key says where to set it",
          { let p = GeminiProvider(config: GeminiConfig(), session: okSession, keyResolver: { nil })
            return (ask(p)?.error as? GeminiError)?.localizedDescription.contains("GEMINI_API_KEY") == true }())
    check("gemini error: a transport failure never prints the key",
          { let p = provider(okSession); p.config.baseURL = "http://127.0.0.1:1/\(secret)"
            let message = (ask(p)?.error as? LocalizedError)?.errorDescription ?? ""
            return !message.contains(secret) }())

    // Cancel and timeout.
    let hang = GeminiStub.session(.init(chunks: [Data(sse("partial ").utf8)], hang: true))
    let slow = provider(hang)
    var cancelled = false, seconds = 99.0
    let cancelRan: Bool? = runBlocking {
        let start = Date()
        let task = Task { @MainActor in try await slow.ask(instructions: "S", prompt: "p", attachments: [], effort: nil) { _ in } }
        try? await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        do { try await task.value } catch is CancellationError { cancelled = true } catch {}
        seconds = Date().timeIntervalSince(start)
        return true
    }
    check("gemini: cancelling the task (Escape) ends the HTTP stream promptly with CancellationError", cancelRan == true && cancelled && seconds < 3)
    let stopped: Bool? = runBlocking {
        let task = Task { @MainActor in try await slow.ask(instructions: "S", prompt: "p", attachments: [], effort: nil) { _ in } }
        try? await Task.sleep(nanoseconds: 300_000_000)
        slow.stop()
        do { try await task.value; return false } catch { return true }
    }
    check("gemini: stop() also cancels an open stream", stopped == true)
    let timed = ask(provider(GeminiStub.session(.init(chunks: [], hang: true)), timeout: 0.4))
    check("gemini: a stalled stream times out with a plain message", (timed?.error as? GeminiError) == .timeout(0) && (timed?.seconds ?? 9) < 3)

    // Keys.
    check("gemini key: the environment wins over the Keychain",
          GeminiKey.resolve(environment: ["GEMINI_API_KEY": " envkey \n"], keychain: { "kc" }) == "envkey"
          && GeminiKey.resolve(environment: [:], keychain: { "kc" }) == "kc"
          && GeminiKey.resolve(environment: ["GEMINI_API_KEY": "  "], keychain: { nil }) == nil)
    check("gemini key: redaction removes the key from any text", GeminiKey.redact("bad \(secret) here", key: secret) == "bad [key] here")
    check("gemini config: model aliases and unsafe model ids",
          GeminiConfig.resolveModel("pro") == "gemini-4-carbon" && GeminiConfig.resolveModel("flash") == "gemini-4-hydrogen"
          && GeminiConfig.resolveModel("gemini-3.8-flash") == "gemini-3.8-flash"
          && GeminiConfig(model: "a/../b?x=1").modelIsSafe == false && GeminiConfig().modelIsSafe)
    let testResult: String? = runBlocking {
        await GeminiProvider.testKey(secret, baseURL: "http://127.0.0.1:9/v1beta", session: GeminiStub.session(.init(chunks: [Data("{\"models\":[]}".utf8)])))
    }
    check("gemini Settings Test: GET models with the key in the header only",
          testResult?.contains("works") == true && GeminiStub.requests.first?.url.path.hasSuffix("/models") == true
          && GeminiStub.requests.first?.headers["x-goog-api-key"] == secret && !(GeminiStub.requests.first?.url.absoluteString.contains(secret) ?? true))
    let badTest: String? = runBlocking {
        await GeminiProvider.testKey(secret, baseURL: "http://127.0.0.1:9/v1beta",
                                     session: GeminiStub.session(.init(status: 400, chunks: [Data("{\"error\":{\"message\":\"API key not valid\"}}".utf8)])))
    }
    check("gemini Settings Test: a bad key is reported as a bad key", badTest?.contains("rejected the API key") == true)

    // Factory and bake-off syntax.
    check("ORE_PROVIDER=gemini selects the Gemini provider",
          AgentProviders.kind(["ORE_PROVIDER": "gemini"]) == .gemini && AgentProviders.make(environment: ["ORE_PROVIDER": "gemini"]) is GeminiProvider)
    check("bake-off: gemini/<model>, gemini/pro, bare gemini and non-gemini specs",
          Bakeoff.geminiModel("gemini/gemini-4-carbon") == "gemini-4-carbon" && Bakeoff.geminiModel("gemini/pro") == "gemini-4-carbon"
          && Bakeoff.geminiModel("gemini/flash") == "gemini-4-hydrogen" && Bakeoff.geminiModel("gemini") == "gemini-4-hydrogen"
          && Bakeoff.geminiModel("codex") == nil && Bakeoff.geminiModel("opencode/gemini-x") == nil)

    // Reference research: validation and caps.
    let parts = (0..<40).map { "{\"name\":\"part\($0)\",\"shape\":\"cylinder radius 1 {inject}\",\"proportions\":\"\($0) times the base\",\"material\":\"steel\",\"attachesTo\":\"body\"}" }
    let json = "Here you go:\n```json\n{\"object\":\"Widget\",\"overall\":\"\(String(repeating: "long ", count: 100))\",\"parts\":[\(parts.joined(separator: ","))]}\n```"
    let structure = ReferenceResearch.parse(text: json)
    check("research: JSON inside fences and prose is parsed, parts capped at 24, text capped",
          structure?.parts.count == 24 && (structure?.overall.count ?? 999) <= 200 && structure?.object == "Widget")
    check("research: braces, quotes and control characters are stripped from searched text",
          structure?.parts.first?.shape == "cylinder radius 1 inject" && ReferenceResearch.clean("a\u{0}b\n\"c\"", max: 10) == "a b c")
    check("research: the prompt block is labelled and at most 3000 bytes",
          (structure?.promptBlock.utf8.count ?? 99999) <= 3000 && structure?.promptBlock.hasPrefix("REFERENCE (verified by search) for Widget") == true)
    check("research: unusable answers are rejected (no object, fewer than two parts, not JSON, oversize, duplicate names)",
          ReferenceResearch.parse(text: "{\"object\":\"\",\"parts\":[]}") == nil && ReferenceResearch.parse(text: "no json") == nil
          && ReferenceResearch.parse(text: "{\"object\":\"x\",\"parts\":[{\"name\":\"a\",\"shape\":\"box\"}]}") == nil
          && ReferenceResearch.parse(text: "{\"object\":\"x\",\"parts\":[{\"name\":\"a\",\"shape\":\"box\"},{\"name\":\"A\",\"shape\":\"box\"}]}") == nil
          && ReferenceResearch.parse(text: "{\"object\":\"x\",\"pad\":\"" + String(repeating: "z", count: 70_000) + "\"}") == nil)
    let names = AssemblyCatalog.all.map(\.name)
    check("research: runs for a 3D ask about a new object, not for chat, library objects or when disabled",
          ReferenceResearch.shouldResearch(question: "show me a 3D model of a stapler", assemblyNames: names, environment: [:])
          && !ReferenceResearch.shouldResearch(question: "why is the sky blue", assemblyNames: names, environment: [:])
          && !ReferenceResearch.shouldResearch(question: "show me a 3D \(names.first ?? "turbofan")", assemblyNames: names, environment: [:])
          && !ReferenceResearch.shouldResearch(question: "show me a 3D stapler", assemblyNames: names, environment: ["ORE_GEMINI_RESEARCH": "0"]))

    // Research call through the fake server: google_search tool, key header, reference images, budget.
    let researchJSON = "{\"object\":\"Stapler\",\"overall\":\"15 cm long\",\"parts\":[{\"name\":\"base\",\"shape\":\"box\"},{\"name\":\"arm\",\"shape\":\"box\"}]}"
    let responseBody = try! JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": [["text": researchJSON]]]]]])
    let researcher = provider(GeminiStub.session(.init(chunks: [responseBody])))
    let found: ReferenceStructure?? = runBlocking { await researcher.research(question: "3D stapler", images: [png], budget: 5) }
    let researchBody = (try? JSONSerialization.jsonObject(with: GeminiStub.requests.first?.body ?? Data())) as? [String: Any]
    let tools = researchBody?["tools"] as? [[String: Any]]
    let researchParts = ((researchBody?["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]]) ?? []
    check("research: calls generateContent with the google_search tool and a reference image, and returns the structure",
          (found ?? nil)?.object == "Stapler" && tools?.first?["google_search"] != nil && researchParts.first?["inlineData"] != nil
          && GeminiStub.requests.first?.url.absoluteString.contains(":generateContent") == true
          && GeminiStub.requests.first?.headers["x-goog-api-key"] == secret && !(GeminiStub.requests.first?.url.absoluteString.contains(secret) ?? true))
    let start = Date()
    let slowResearch: ReferenceStructure?? = runBlocking { await provider(GeminiStub.session(.init(chunks: [], hang: true))).research(question: "3D x", images: [], budget: 0.4) }
    check("research: a stalled search gives up inside its budget and returns nil", (slowResearch ?? nil) == nil && Date().timeIntervalSince(start) < 3)
    let failedResearch: ReferenceStructure?? = runBlocking { await provider(GeminiStub.session(.init(status: 429, chunks: [Data("{}".utf8)]))).research(question: "3D x", images: [], budget: 2) }
    check("research: an error response skips quietly", (failedResearch ?? nil) == nil)

    // Two-step flow: speak first, research feeds the scene beats appended to the same stream.
    let talk = "{\"say\":\"A stapler clamps paper with a staple.\",\"marks\":[]}\n{\"say\":\"Let me build it for you.\",\"marks\":[]}"
    let scene = "{\"say\":\"Here is the stapler.\",\"marks\":[{\"do\":\"label3d\",\"stageID\":\"s1\",\"partID\":\"base\",\"text\":\"Base\"}]}\n"
    let scripted = ScriptedProvider(answers: [talk, scene], structure: structure)
    let agent = CodexAgent(memory: ConversationMemory(fileURL: nil), provider: scripted)
    var done: [Int] = []
    let ran: Bool? = runBlocking {
        do { try await agent.answer("show me a 3D model of a stapler", canvas: CGSize(width: 800, height: 600)) { if case let .beatDone(id, _) = $0 { done.append(id) } }; return true }
        catch { return false }
    }
    check("two-step: talk beats first, then research-fed scene beats continue the same beat numbering",
          ran == true && scripted.prompts.count == 2 && scripted.researched == 1 && done == [0, 1, 2]
          && scripted.prompts[0].contains("step 1 of 2") && !scripted.prompts[0].contains("REFERENCE (verified by search)")
          && scripted.prompts[1].contains("step 2 of 2") && scripted.prompts[1].contains("REFERENCE (verified by search) for Widget")
          && scripted.prompts[1].contains("A stapler clamps paper with a staple."))
    let plain = ScriptedProvider(answers: ["{\"say\":\"Because of scattering.\",\"marks\":[]}\n"])
    let plainAgent = CodexAgent(memory: ConversationMemory(fileURL: nil), provider: plain)
    let plainRan: Bool? = runBlocking { (try? await plainAgent.answer("why is the sky blue", canvas: CGSize(width: 800, height: 600)) { _ in }) != nil }
    check("two-step: a plain question stays a single call with no research", plainRan == true && plain.prompts.count == 1 && plain.researched == 0)
    let skipped = ScriptedProvider(answers: [talk, scene], structure: nil)
    let skipAgent = CodexAgent(memory: ConversationMemory(fileURL: nil), provider: skipped)
    let skipRan: Bool? = runBlocking { (try? await skipAgent.answer("draw a 3D stapler", canvas: CGSize(width: 800, height: 600)) { _ in }) != nil }
    check("two-step: when research fails the scene is still written, without a REFERENCE block",
          skipRan == true && skipped.prompts.count == 2 && !skipped.prompts[1].contains("REFERENCE (verified"))

    // Prompt size and CLI flag.
    let promptBytes = AgentPrompt.instructionsWithCatalog(canvas: CGSize(width: 1440, height: 900)).utf8.count
    check("prompt: instructions with catalog stay under 24000 bytes (\(promptBytes))", promptBytes < 24000)
    let flags = AskRunner.splitImages(["draw", "a", "stapler", "--image", "~/a.png", "--image", "b.png", "--image", "c.png", "--image", "d.png"])
    check("ore ask: --image collects up to 3 reference files and leaves the question",
          flags.question == "draw a stapler" && flags.images.count == 3 && flags.images[1].lastPathComponent == "b.png"
          && !flags.images[0].path.hasPrefix("~"))
}

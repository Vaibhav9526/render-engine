import AppKit
import Foundation
import OREAgent
import OREScene

/// A provider that answers from a canned string, in chunks, with no network.
@MainActor
final class FakeProvider: AgentProvider {
    var chunks: [String]
    var failure: Error?
    private(set) var asked = 0
    private(set) var lastPrompt = ""
    private(set) var lastAttachments: [URL] = []
    init(chunks: [String], failure: Error? = nil) { self.chunks = chunks; self.failure = failure }
    func ask(instructions: String, prompt: String, attachments: [URL], effort: String?,
             onText: @escaping (String) -> Void) async throws {
        asked += 1
        lastPrompt = prompt
        lastAttachments = attachments
        for chunk in chunks { onText(chunk) }
        if let failure { throw failure }
    }
}

/// Runs an async block to completion from the synchronous selftest.
@MainActor
func runBlocking<T>(_ body: @escaping @MainActor () async -> T) -> T? {
    var result: T?
    var done = false
    Task { @MainActor in result = await body(); done = true }
    let deadline = Date().addingTimeInterval(60)
    while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return result
}

@MainActor
func providerTests() {
    // Opinions get speech only.
    check("opinion and advice questions are talk-only; explain and draw questions are not",
          MediumGuard.isTalkOnly("Do you think I should learn Rust?") && MediumGuard.isTalkOnly("what's your opinion on tabs")
          && !MediumGuard.isTalkOnly("how does a crankshaft work") && !MediumGuard.isTalkOnly("draw a rubics cube"))
    let drawn = beat(#"{"say":"Sure.","marks":[{"do":"circle","at":[100,100],"r":20},{"do":"suggest","text":"Tell me more"}]}"#)
    if case .beatDone(_, let kept)? = MediumGuard.filter(.beatDone(beatID: 0, beat: drawn)) {
        check("the guard removes drawing marks and keeps the suggestions", kept.marks.allSatisfy { $0.kind == "suggest" } && !kept.marks.isEmpty)
    } else { check("the guard removes drawing marks and keeps the suggestions", false) }
    // Closed casings become glass so inner parts show.
    func casingParts(_ json: String) -> [StagePart] {
        let b = beat(#"{"say":"x","marks":[{"do":"stage3d","rect":[10,10,400,300],"parts":\#(json)}]}"#)
        return StageBuilder.inkScene(width: 1440, height: 900, beats: [b], lineDurations: [3]).stage?.parts ?? []
    }
    let enclosed = casingParts(#"[{"kind":"box","name":"shell","size":[2,0.4,1],"mat":"steel"},{"kind":"box","name":"core","pos":[0,0,0],"size":[1,0.1,0.5],"mat":"black"}]"#)
    check("a box that encloses another part becomes glass; the inner part stays solid", enclosed[0].opacity == 0.3 && enclosed[1].opacity == nil)
    let separate = casingParts(#"[{"kind":"box","name":"base","size":[2,0.4,1],"mat":"steel"},{"kind":"box","name":"top","pos":[0,1,0],"size":[1,0.1,0.5],"mat":"black"}]"#)
    check("a box with nothing inside stays solid", separate[0].opacity == nil)
    // Generic motion: working part names turn or slide without a table.
    MotionInference.enabled = true
    defer { MotionInference.enabled = false }
    let unlisted = beat(#"{"say":"x","marks":[{"do":"stage3d","rect":[10,10,400,300],"parts":[{"kind":"cyl","name":"flywheel","r":0.5,"h":0.2,"axis":"z"},{"kind":"cyl","name":"piston","r":0.2,"h":0.6},{"kind":"box","name":"housing","size":[2,1,1]}]}]}"#)
    let inferred = StageBuilder.parts(from: unlisted.marks.first { $0.kind == "stage3d" }!)
    check("inference spins a flywheel and slides a piston but leaves the housing still", inferred.count == 3
          && inferred[0].loops?.first?.type == "spin" && inferred[1].loops?.first?.type == "bob" && inferred[2].loops == nil)
    let authored = beat(#"{"say":"x","marks":[{"do":"stage3d","rect":[10,10,400,300],"parts":[{"kind":"cyl","name":"flywheel","r":0.5,"h":0.2,"loop":[{"type":"pulse"}]},{"kind":"cyl","name":"piston","r":0.2,"h":0.6}]}]}"#)
    check("a stage the model already animated is left alone",
          StageBuilder.parts(from: authored.marks.first { $0.kind == "stage3d" }!).last?.loops == nil)
    let named = beat(#"{"say":"x","marks":[{"do":"stage3d","rect":[10,10,400,300],"parts":[{"kind":"cyl","name":"shaft","loop":[{"type":"spin","axis":"z","period":2}]},{"kind":"box","name":"arm","parent":"shaft","size":[1,0.1,0.1],"pos":[0.5,0,0]}]}]}"#)
    let namedStage = named.marks.first { $0.kind == "stage3d" }
    check("a parent given by name is read", namedStage?.parts?.last?.parentName == "shaft")
    check("the swing loop type is accepted with degrees up to 90", StagePartLoop(type: "swing", amp: 30).problem == nil && StagePartLoop(type: "swing", amp: 120).problem != nil)
    // Keys live in a private file, not the Keychain.
    let keyFile = FileManager.default.temporaryDirectory.appendingPathComponent("ore-keys-test-\(UUID().uuidString)/keys.json")
    defer { try? FileManager.default.removeItem(at: keyFile.deletingLastPathComponent()) }
    try? LocalKeys.write("sarvam", "test-key-1", file: keyFile)
    try? LocalKeys.write("gemini", "test-key-2", file: keyFile)
    let mode = ((try? FileManager.default.attributesOfItem(atPath: keyFile.path))?[.posixPermissions] as? NSNumber)?.intValue
    check("the key file is private (0600) and keeps each key under its account",
          mode == 0o600 && LocalKeys.read("sarvam", file: keyFile) == "test-key-1" && LocalKeys.read("gemini", file: keyFile) == "test-key-2"
          && LocalKeys.read("nope", file: keyFile) == nil)
    try? LocalKeys.remove("sarvam", file: keyFile)
    check("removing one key leaves the others", LocalKeys.read("sarvam", file: keyFile) == nil && LocalKeys.read("gemini", file: keyFile) == "test-key-2")
    check("a what-is question is explained (no parts tour) and gets the photo lookup for its subject",
          ReferenceLookup.subject(of: "Can you tell me what is a gyratory crusher?") == "gyratory crusher"
          && AgentPrompt.isExplain("Can you tell me what is a gyratory crusher?") && !AgentPrompt.isExplain("Render a chair")
          && AgentPrompt.stepTwo(said: [], reference: nil, explain: true).contains("EXPLAIN IT")
          && !AgentPrompt.stepTwo(said: [], reference: nil, explain: true).contains("ONE BEAT PER BUILD STEP"))
    // Sarvam Prism routes a drawing: simple subjects skip thinking and the lookup.
    let prismSure = Data(#"{"answers":{"detail":{"type":"choice","choice":"simple","probabilities":{"simple":0.91,"detailed":0.09}},"medium":{"type":"choice","choice":"model3d","probabilities":{"model3d":0.88,"talk":0.12}}}}"#.utf8)
    let prismUnsure = Data(#"{"answers":{"detail":{"type":"choice","choice":"simple","probabilities":{"simple":0.6,"detailed":0.4}},"medium":{"type":"choice","choice":"talk","probabilities":{"talk":0.5,"model3d":0.5}}}}"#.utf8)
    check("explicit sketch requests override physical subject routing",
          PrismRouter.requestedMedium("Sketch a human torso") == .sketch
          && PrismRouter.requestedMedium("Draw a 2D violin") == .sketch
          && PrismRouter.requestedMedium("Build a 3D model from this sketch") == .model3d
          && PrismRouter.requestedMedium("Draw a violin") == nil)
    check("a sketch reference search uses the subject before the label instructions",
          ReferenceLookup.subject(of: "Sketch a botanical leaf in color, label the veins and stem") == "botanical leaf")
    check("route the teaching goal without a spoken medium",
          PrismRouter.resolve("How does a water cycle work?", predicted: .model3d, spatial: false) == .sketch
          && PrismRouter.resolve("Explain how the gears mesh", predicted: .talk, spatial: false) == .model3d
          && PrismRouter.resolve("Explain this", predicted: .card, spatial: true) == nil
          && PrismRouter.resolve("Just talk about the water cycle", predicted: .sketch, spatial: false) == .talk
          && !MediumGuard.isTalkOnly("Are you able to sketch an apple?")
          && !PrismRouter.Decision(medium: .sketch).needsReference)
    check("straightforward diagrams skip extra planning while detailed drawings keep it",
          PrismRouter.quickDiagram("How does a request travel from browser to server?")
          && !PrismRouter.quickDiagram("Draw a detailed water cycle")
          && !PrismRouter.quickDiagram("Sketch an orchid"))
    check("ordinary models take the direct path while detailed and cutaway requests keep planning",
          !PrismRouter.Decision(medium: .model3d).needsPlanning("Show a wheel")
          && PrismRouter.Decision(detail: .simple).needsPlanning("Make a cutaway of the pump")
          && PrismRouter.Decision(detail: .detailed).needsPlanning("Show a gearbox"))
    let prismInside = Data(##"{"answers":{"depth":{"choice":"learn","probabilities":{"learn":0.9}},"view":{"choice":"inside","probabilities":{"inside":0.8}}}}"##.utf8)
    check("Prism: teach-or-simple and inside-or-outside; a body-system question opens up even when Prism is unsure",
          PrismRouter.parse(prismInside) == PrismRouter.Decision(depth: .learn, view: .inside)
          && PrismRouter.Decision().needsDissect("How does respiration take place?")
          && !PrismRouter.Decision().needsDissect("Show me a wine glass")
          && !PrismRouter.Decision(view: .outside).needsDissect("How does respiration take place?"))
    let prismRequest = try? PrismRouter.request(question: "draw a cup", key: "k")
    let prismBody = prismRequest?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let prismQuestions = prismBody?["questions"] as? [String: Any]
    check("Prism: sure answers route (medium and detail), unsure or broken ones keep the defaults; one call to sarvam-prism on /v2/systemone",
          PrismRouter.parse(prismSure) == PrismRouter.Decision(detail: .simple, medium: .model3d)
          && PrismRouter.parse(prismUnsure) == PrismRouter.Decision() && PrismRouter.parse(Data("x".utf8)) == PrismRouter.Decision()
          && prismRequest?.url?.absoluteString == "https://api.sarvam.ai/v2/systemone" && prismBody?["model"] as? String == "sarvam-prism"
          && prismQuestions?["medium"] != nil && prismQuestions?["detail"] != nil
          && prismQuestions?["depth"] != nil && prismQuestions?["view"] != nil
          && prismRequest?.value(forHTTPHeaderField: "api-subscription-key") == "k"
          && PrismRouter.directive(.talk).contains("TALK") && PrismRouter.directive(.model3d).contains("3D MODEL"))
    // Sarvam (DeepSeek V4.1 Flash).
    check("ORE_PROVIDER=sarvam selects the Sarvam provider", AgentProviders.kind(["ORE_PROVIDER": "sarvam"]) == .sarvam
          && AgentProviders.make(environment: ["ORE_PROVIDER": "sarvam"]) is SarvamProvider)
    check("Sarvam defaults to the cheap base DeepSeek V4.1 Flash on the /v2 API, screenshots off",
          SarvamConfig.fromEnvironment([:], defaults: UserDefaults(suiteName: "ore.sarvam.test")!).model == "deepseekv4.1-flash-1017"
          && SarvamConfig.defaultBaseURL == "https://api.sarvam.ai/v2"
          && SarvamConfig.fromEnvironment([:], defaults: UserDefaults(suiteName: "ore.sarvam.test")!).sendScreenshots == false
          && SarvamConfig.fromEnvironment(["ORE_SARVAM_MODEL": "deepseekv4.1-flash-1017-interactive", "ORE_SARVAM_SEND_IMAGES": "1"]).model == "deepseekv4.1-flash-1017-interactive")
    check("ORE effort maps to Sarvam reasoning_effort: drawing steps think (low by default, ORE_SARVAM_REASONING overrides), quick replies do not",
          SarvamConfig.reasoningEffort("xhigh", environment: [:]) == "max" && SarvamConfig.reasoningEffort("high", environment: [:]) == "low"
          && SarvamConfig.reasoningEffort(nil, environment: [:]) == "none" && SarvamConfig.reasoningEffort("medium", environment: [:]) == "low"
          && SarvamConfig.reasoningEffort("medium", environment: ["ORE_SARVAM_REASONING": "low"]) == "low")
    let sarvamRequest = try? SarvamRequest.stream(config: SarvamConfig(), key: "k", instructions: "sys", prompt: "hi", images: [], effort: "medium")
    let sarvamBody = (sarvamRequest?.httpBody).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    check("the Sarvam request is a streaming chat completion with the key header and a string user message",
          sarvamRequest?.url?.absoluteString == "https://api.sarvam.ai/v2/chat/completions" && sarvamRequest?.value(forHTTPHeaderField: "api-subscription-key") == "k"
          && sarvamBody?["stream"] as? Bool == true && sarvamBody?["reasoning_effort"] as? String == SarvamConfig.reasoningEffort("medium")
          && ((sarvamBody?["messages"] as? [[String: Any]])?.last?["content"] as? String) == "hi")
    var sse = SarvamSSEParser()
    check("the Sarvam stream parser yields content, ignores reasoning, reports finish and done",
          sse.feed(line: #"data: {"choices":[{"delta":{"reasoning_content":"hmm"}}]}"#).isEmpty
          && sse.feed(line: #"data: {"choices":[{"delta":{"content":"Hi"}}]}"#) == [.text("Hi")]
          && sse.feed(line: #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#) == [.finish("stop")]
          && sse.feed(line: "data: [DONE]") == [.done] && sse.feed(line: ": keepalive").isEmpty)
    check("Sarvam errors are plain and redact the key",
          SarvamError.from(status: 401, body: Data(), key: "k") == .badKey && SarvamError.from(status: 503, body: Data(), key: nil) == .server(503)
          && { if case .rateLimited(let d) = SarvamError.from(status: 429, body: Data(#"{"error":{"message":"slow down sk-123"}}"#.utf8), key: "sk-123") { return !d.contains("sk-123") }; return false }())
    // Small talk: no model for a greeting.
    check("hello, thanks and how are you get a fixed reply; real questions do not",
          SmallTalk.reply(to: "Hello.") != nil && SmallTalk.reply(to: "hey there!") != nil && SmallTalk.reply(to: "Thank you") != nil
          && SmallTalk.reply(to: "how are you?") != nil && SmallTalk.reply(to: "hello how do I create a github repo") == nil
          && SmallTalk.reply(to: "") == nil)
    check("a small-talk reply is a valid beat line",
          SmallTalk.beatLine("Hi \"you\"!") == "{\"say\":\"Hi \\\"you\\\"!\",\"marks\":[]}\n")
    // Subject guard: draw exactly what was asked.
    check("subject of 'draw a rubics cube' is the object, spelling variants merge",
          SubjectGuard.subject(of: "draw a rubics cube") == "rubics cube" && SubjectGuard.tokens(of: "rubics cube") == ["rubik", "cube"]
          && SubjectGuard.tokens(of: "Rubik's cube") == ["rubik", "cube"])
    check("an ordinary question has no subject to guard", SubjectGuard.subject(of: "what is the capital of france") == nil)
    func beat(_ json: String) -> Beat {
        var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
        for event in parser.feed(json + "\n") { if case let .beatDone(_, beat) = event { return beat } }
        return Beat(say: "", marks: [])
    }
    let plain = [beat(#"{"say":"A cube.","marks":[{"do":"card","rect":[300,90,840,620],"text":"cube"},{"do":"stage3d","stageID":"s1","parts":[{"kind":"box","name":"box","size":[1,1,1]}]}]}"#)]
    let rubik = [beat(#"{"say":"A Rubik's cube.","marks":[{"do":"card","rect":[300,90,840,620],"text":"Rubik's cube"}]}"#)]
    check("a plain cube fails the 'rubics cube' check", SubjectGuard.check(question: "draw a rubics cube", beats: plain)?.missing == ["rubik"])
    check("an answer that names the Rubik's cube passes", SubjectGuard.check(question: "draw a rubics cube", beats: rubik)?.ok == true)
    check("a talk-only answer is not checked", SubjectGuard.check(question: "draw a rubics cube", beats: [beat(#"{"say":"ok","marks":[]}"#)]) == nil)
    check("the directive names the subject and is empty for ordinary questions",
          SubjectGuard.directive(for: "rubics cube").contains("rubics cube") && SubjectGuard.directive(for: nil).isEmpty)
    check("the prompt carries the draw-exactly and needed-pictures rules",
          AgentPrompt.instructions(canvas: CGSize(width: 1440, height: 900)).contains("DRAW WHAT WAS ASKED, EXACTLY")
          && AgentPrompt.instructions(canvas: CGSize(width: 1440, height: 900)).contains("MEDIUM POLICY"))
    // Selection by environment.
    check("the default provider is Sarvam (DeepSeek V4.1 Flash)", AgentProviders.kind([:]) == .sarvam)
    check("ORE_PROVIDER=codex still selects Codex", AgentProviders.kind(["ORE_PROVIDER": "codex"]) == .codex)
    check("ORE_PROVIDER=opencode selects opencode", AgentProviders.kind(["ORE_PROVIDER": "opencode"]) == .opencode)
    check("ORE_PROVIDER is case-insensitive and unknown values fall back to the default",
          AgentProviders.kind(["ORE_PROVIDER": "OpenCode"]) == .opencode && AgentProviders.kind(["ORE_PROVIDER": "nope"]) == .sarvam)
    let suite = UserDefaults(suiteName: "ore.provider.test")!
    suite.removePersistentDomain(forName: "ore.provider.test")
    suite.set("gemini", forKey: AgentProviders.defaultsKey)
    check("the Settings choice applies when ORE_PROVIDER is unset", AgentProviders.kind([:], defaults: suite) == .gemini)
    check("ORE_PROVIDER overrides the Settings choice", AgentProviders.kind(["ORE_PROVIDER": "opencode"], defaults: suite) == .opencode)
    suite.set("garbage", forKey: AgentProviders.defaultsKey)
    check("a bad stored provider falls back to the default", AgentProviders.kind([:], defaults: suite) == .sarvam)
    suite.removePersistentDomain(forName: "ore.provider.test")
    check("the factory builds the Sarvam provider by default and Codex on request",
          AgentProviders.make(environment: [:]) is SarvamProvider && AgentProviders.make(environment: ["ORE_PROVIDER": "codex"]) is CodexAppServer)
    check("the factory builds the opencode provider on request",
          AgentProviders.make(environment: ["ORE_PROVIDER": "opencode"]) is OpenCodeProvider)
    check("opencode model defaults to deepseek-v4.1-flash-free and qualifies bare names",
          OpenCodeConfig.fromEnvironment([:]).qualifiedModel == "opencode/deepseek-v4.1-flash-free"
          && OpenCodeConfig.fromEnvironment(["ORE_OPENCODE_MODEL": "hy4-flash-free"]).qualifiedModel == "opencode/hy4-flash-free"
          && OpenCodeConfig.fromEnvironment(["ORE_OPENCODE_MODEL": "opencode/x"]).qualifiedModel == "opencode/x")
    check("opencode arguments use run --format json -m and the message last",
          OpenCodeProvider.arguments(model: "opencode/m", message: "hi") == ["run", "--format", "json", "-m", "opencode/m", "hi"])
    let env = OpenCodeProvider.environment(from: ["PATH": "/bin", "HOME": "/h", "ELEVENLABS_API_KEY": "secret", "OPENAI_API_KEY": "secret"])
    check("opencode child gets only PATH and HOME", env == ["PATH": "/bin", "HOME": "/h"])

    // opencode JSON events.
    let sample = """
    {"type":"step_start","timestamp":1,"part":{"type":"step-start"}}
    not json at all
    {"type":"text","timestamp":2,"part":{"type":"text","text":"{\\"say\\":\\"Hello.\\",\\"marks\\":[]}\\n"}}
    {"type":"step_finish","timestamp":3,"part":{"type":"step-finish"}}
    """
    let parsed = OpenCodeEvents.parse(sample)
    check("opencode events: the text event is extracted, junk lines skipped",
          parsed.text == "{\"say\":\"Hello.\",\"marks\":[]}\n" && parsed.events == 3 && parsed.error == nil)
    check("opencode events: an error event is reported",
          OpenCodeEvents.parse(#"{"type":"error","error":{"name":"APIError","data":{"message":"quota"}}}"#).error == "quota")
    check("opencode events: top-level text field is accepted",
          OpenCodeEvents.parse(#"{"type":"text","text":"abc"}"#).text == "abc")
    check("opencode events: empty output has no text", OpenCodeEvents.parse("").text.isEmpty)

    // A fake provider drives CodexAgent end to end, with no network and no memory file.
    let line = #"{"say":"A lever turns about a pivot.","marks":[{"do":"text","at":[100,100],"text":"pivot"}]}"# + "\n"
    let fake = FakeProvider(chunks: [String(line.prefix(30)), String(line.dropFirst(30))])
    let agent = CodexAgent(memory: ConversationMemory(fileURL: nil), provider: fake)
    var events: [BeatStreamEvent] = []
    let ok: Bool? = runBlocking {
        do {
            try await agent.answer("how does a lever work", canvas: CGSize(width: 800, height: 600), plan: .init(medium: .model3d, depth: .learn, view: .outside), onEvent: { events.append($0) })
            return true
        } catch { return false }
    }
    check("CodexAgent streams a fake provider's chunks through the parser",
          ok == true && fake.asked == 1 && events.contains { if case .beatDone = $0 { return true }; return false })
    check("Prism learning without a cutaway adds only the teaching block",
          fake.lastPrompt.contains(AgentPrompt.explain) && !fake.lastPrompt.contains(AgentPrompt.dissect))
    let routed = runBlocking {
        let canvas = CGSize(width: 800, height: 600)
        do {
            try await agent.answer("What is the capital of France?", canvas: canvas, plan: .init(medium: .talk, depth: .simple)) { _ in }
            guard !fake.lastPrompt.contains("EXPLAIN IT") else { return false }
            try await agent.answer("Show the inside of a motor", canvas: canvas,
                                   plan: .init(medium: .model3d, depth: .simple, view: .inside)) { _ in }
            guard !fake.lastPrompt.contains("EXPLAIN IT"), fake.lastPrompt.contains(AgentPrompt.dissect) else { return false }
            try await agent.answer("Respiration", canvas: canvas, plan: .init(medium: .model3d, depth: .learn, view: .inside)) { _ in }
            return fake.lastPrompt.contains(AgentPrompt.explain) && fake.lastPrompt.contains(AgentPrompt.dissect)
        } catch { return false }
    }
    check("Prism controls the five-beat teaching and dissection blocks independently", routed == true)
    check("inside takes priority over a process diagram but respects explicit media and screen questions",
          PrismRouter.resolve("How does photosynthesis work?", predicted: .sketch, spatial: false, dissect: true) == .model3d
          && PrismRouter.resolve("Sketch a cell", predicted: .model3d, spatial: false, dissect: true) == .sketch
          && PrismRouter.resolve("Explain this heart", predicted: .model3d, spatial: true, dissect: true) == nil
          && !PrismRouter.Decision(medium: .talk, depth: .simple).needsDissect("How many chambers in a heart?")
          && PrismRouter.Decision().teaches("Why do lungs expand?"))
    let failing = FakeProvider(chunks: [], failure: CodexServerError.timeout("test"))
    let failAgent = CodexAgent(memory: ConversationMemory(fileURL: nil), provider: failing)
    let threw: Bool? = runBlocking {
        do { try await failAgent.answer("x", canvas: CGSize(width: 800, height: 600), plan: .init(), onEvent: { _ in }); return false } catch { return true }
    }
    check("a failing provider surfaces its error", threw == true)

    bakeoffTests()
}

@MainActor
func bakeoffTests() {
    let jet = BakeoffPrompt(id: "jet", text: "jet engine in 3D")
    let talk = BakeoffPrompt(id: "talk", text: "why is the sky blue", talkOnly: true)
    let stage = #"{"say":"Here is a small engine.","marks":[{"do":"card","rect":[300,90,840,620],"text":"engine","board":"dot"},{"do":"stage3d","stageID":"e","rect":[320,130,800,540],"camera":{"orbit":0},"parts":[{"kind":"cyl","id":"shaft","axis":"x","pos":[0,0,0],"r":0.2,"h":3,"mat":"chrome"},{"kind":"box","id":"block","pos":[0,0,0],"size":[1,1,1],"bevel":0.03,"mat":"iron"}]}]}"#
        + "\n" + #"{"say":"The shaft carries the spin.","marks":[{"do":"label3d","stageID":"e","partName":"shaft","text":"shaft"}]}"# + "\n"
    let good = Bakeoff.analyze(raw: .init(text: stage, error: nil, wall: 12, firstText: 12), prompt: jet, render: false)
    check("bakeoff: beats, parts, labels, kinds and stage are computed from canned output",
          good.error == nil && good.beats == 2 && good.stageParts == 2 && good.labels == 1 && good.hasStage
          && good.jsonLines == 2 && good.nonEmptyLines == 2 && good.kinds == ["card", "label3d", "stage3d"])
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ore-bakeoff-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let png = dir.appendingPathComponent("a.png")
    let rendered = Bakeoff.analyze(raw: .init(text: stage, error: nil, wall: 1, firstText: nil), prompt: jet, render: true, pngPath: png)
    check("bakeoff: the canned 3D answer renders a non-blank PNG (or reports why not)",
          rendered.renderedNonBlank && FileManager.default.fileExists(atPath: png.path))
    let spoken = #"{"say":"Because air scatters blue light most.","marks":[]}"# + "\n"
    let talkOK = Bakeoff.analyze(raw: .init(text: spoken, error: nil, wall: 2, firstText: 2), prompt: talk, render: false)
    check("bakeoff: a talk answer with no marks is clean", talkOK.talkClean == true && talkOK.beats == 1 && talkOK.marks == 0)
    let talkBad = Bakeoff.analyze(raw: .init(text: stage, error: nil, wall: 2, firstText: 2), prompt: talk, render: false)
    check("bakeoff: a talk answer with marks is flagged", talkBad.talkClean == false)
    let broken = Bakeoff.analyze(raw: .init(text: "I think a jet engine is...\n{oops", error: nil, wall: 3, firstText: 3), prompt: jet, render: false)
    check("bakeoff: prose and broken JSON give zero beats and no crash", broken.beats == 0 && broken.jsonLines == 0 && !broken.hasStage)
    let failed = Bakeoff.analyze(raw: .init(text: nil, error: "usage limit", wall: 0.5, firstText: nil), prompt: jet, render: true)
    check("bakeoff: a provider error is recorded", failed.error == "usage limit" && failed.beats == 0)
    check("bakeoff: the built-in set has 7 3D/card prompts and 2 talk prompts",
          Bakeoff.builtinPrompts.count == 9 && Bakeoff.builtinPrompts.filter(\.talkOnly).count == 2)

    // Whole run with a canned collector: report and contact sheet are written, a failing model is recorded.
    let rows: [Bakeoff.Row]?? = runBlocking {
        try? await Bakeoff.run(models: ["fake/good", "fake/down"], prompts: [jet, talk], runs: 1, out: dir) { model, prompt in
            if model == "fake/down" { return Bakeoff.Raw(text: nil, error: "usage limit reached", wall: 0.2, firstText: nil) }
            return Bakeoff.Raw(text: prompt.talkOnly ? spoken : stage, error: nil, wall: 5, firstText: 5)
        }
    }
    let report = (try? String(contentsOf: dir.appendingPathComponent("report.md"), encoding: .utf8)) ?? ""
    let sheet = (try? Data(contentsOf: dir.appendingPathComponent("contact-sheet.png"))).flatMap { NSBitmapImageRep(data: $0) }
    check("bakeoff: report.md has a table row per run and the error text",
          (rows ?? nil)?.count == 4 && report.contains("| fake/good | jet |") && report.contains("usage limit reached") && report.contains("## Per model"))
    check("bakeoff: contact-sheet.png is written and has size", (sheet?.pixelsWide ?? 0) > 400 && (sheet?.pixelsHigh ?? 0) > 400)
    try? FileManager.default.removeItem(at: dir)
}

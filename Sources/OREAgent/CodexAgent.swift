import CoreGraphics
import Foundation
import OREScene

public struct CodexConfig {
    public var executable: String
    public var model: String
    public var reasoningEffort: String
    public var timeout: TimeInterval
    /// Codex's speed tier for the model: "priority" is the Fast tier ("2x speed, increased usage" in `codex debug models`).
    /// nil leaves the account default. ORE_CODEX_SERVICE_TIER sets it.
    public var serviceTier: String?

    public init(executable: String = "codex", model: String = "gpt-6.2-sol", reasoningEffort: String = "medium",
                timeout: TimeInterval = 120, serviceTier: String? = nil) {
        self.executable = executable
        self.model = model
        self.reasoningEffort = reasoningEffort
        self.timeout = timeout
        self.serviceTier = serviceTier
    }

    public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> CodexConfig {
        CodexConfig(executable: environment["ORE_CODEX_EXECUTABLE"] ?? "codex",
                    model: environment["ORE_CODEX_MODEL"] ?? "gpt-6.2-sol",
                    reasoningEffort: environment["ORE_CODEX_EFFORT"] ?? "medium",
                    serviceTier: environment["ORE_CODEX_SERVICE_TIER"].flatMap { $0.isEmpty ? nil : $0 })
    }

    var executableURL: URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let candidates = executable.contains("/") ? [executable] :
            (path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"])
                .map { $0 + "/" + executable }
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    var timeoutNanoseconds: UInt64 {
        UInt64((timeout.isFinite ? min(max(timeout, 0.01), 3600) : 120) * 1_000_000_000)
    }
}

public struct AgentScreenshot {
    public let url: URL
    public let display: ScreenshotDisplay

    public init(url: URL, display: ScreenshotDisplay) {
        self.url = url
        self.display = display
    }
}

/// Owns a warm Codex connection and a new parser for each narrated answer.
@MainActor
public final class CodexAgent {
    private let server: any AgentProvider
    /// Which backend this agent was built for, so the app can rebuild it when the Settings choice changes.
    public let providerKind: AgentProviders.Kind
    /// Earlier calls, kept on disk; every answer sees them and adds itself.
    public let memory: ConversationMemory

    /// The provider is chosen by ORE_PROVIDER (codex by default, or opencode) unless one is passed in.
    public init(config: CodexConfig = .fromEnvironment(), memory: ConversationMemory = ConversationMemory(),
                provider: (any AgentProvider)? = nil, defaults: UserDefaults? = .standard) {
        providerKind = AgentProviders.kind(defaults: defaults)
        server = provider ?? AgentProviders.make(codex: config, defaults: defaults)
        self.memory = memory
    }

    public func start() async throws { try await server.start() }

    /// Warm connection plus the next turn's thread, opened before the person has asked anything.
    public func warmUp(canvas: CGSize) async throws {
        try await server.start()
        server.prepare(instructions: AgentPrompt.instructionsWithCatalog(canvas: canvas))
    }
    public func stop() { server.stop() }

    public func plan(_ question: String, spatial: Bool) async -> PrismRouter.Decision {
        if SmallTalk.reply(to: question) != nil || MediumGuard.isTalkOnly(question) { return .init(medium: .talk) }
        var decision = await PrismRouter.decide(question: question, key: SarvamKey.resolve())   // any provider: Prism only needs the Sarvam key
        decision.medium = PrismRouter.resolve(question, predicted: decision.medium, spatial: spatial, dissect: decision.needsDissect(question))
        return decision
    }

    public func answer(_ question: String, canvas: CGSize, screenshots: [AgentScreenshot] = [],
                       spatialContext: String? = nil, localTarget: CGRect? = nil, plan supplied: PrismRouter.Decision? = nil,
                       extraImages: [URL] = [],
                       referenceImages: [URL] = [],
                       queue: SayQueue? = nil,
                       clock: TurnClock? = nil,
                       onEvent: @escaping (BeatStreamEvent) -> Void) async throws {
        let displays = screenshots.map(\.display)
        var parser = BeatStreamParser(canvas: canvas, displays: displays)
        let queue = queue ?? SayQueue()
        let start = ProcessInfo.processInfo.systemUptime
        var completedBeat = false
        var finished: [Beat] = []
        let history = memory.promptBlock()
        defer { memory.record(asked: question, beats: finished) }
        let talkOnly = MediumGuard.isTalkOnly(question)
        func emit(_ rawEvents: [BeatStreamEvent]) {
            let events = talkOnly ? rawEvents.compactMap(MediumGuard.filter) : rawEvents
            queue.ingest(events, at: ProcessInfo.processInfo.systemUptime - start)
            for event in events {
                if case .sayReady = event { clock?.mark(.firstBeat) }
                if case let .beatDone(_, beat) = event { completedBeat = true; finished.append(beat) }
                onEvent(event)
            }
        }
        defer {
            if ProcessInfo.processInfo.environment["ORE_AGENT_TIMING"] == "1" {
                for id in queue.timings.keys.sorted() {
                    guard let times = queue.timings[id] else { continue }
                    func ms(_ value: Double?) -> String { value.map { String(format: "%.0fms", $0 * 1000) } ?? "-" }
                    let log = "agent beat \(id): first_delta=\(ms(queue.firstDeltaAt)) say_ready=\(ms(times.sayReadyAt)) first_mark=\(ms(times.firstMarkAt)) beat_done=\(ms(times.beatDoneAt))\n"
                    FileHandle.standardError.write(Data(log.utf8))
                }
            }
        }
        if let r = localTarget {
            clock?.mark(.modelStart)
            clock?.mark(.firstDelta)
            emit(parser.feed("""
            {"say":"Here it is, inside the outline.","marks":[{"do":"capsule","rect":[\(r.minX),\(r.minY),\(r.width),\(r.height)]}]}

            """))
            emit(parser.finish())
            return
        }
        // Plain greetings, thanks and "how are you" need no model and no screenshot: answer at once.
        if let line = SmallTalk.reply(to: question) {
            clock?.mark(.modelStart)
            clock?.mark(.firstDelta)
            emit(parser.feed(SmallTalk.beatLine(line)))
            emit(parser.finish())
            return
        }
        let profile = ProviderProfile.current   // the one profile hook: effort, notes, lessons, exemplars
        let basePrompt = AgentPrompt.user(question: question, displays: displays, spatialContext: spatialContext,
                                          cropImages: extraImages.count, history: history)
            + SubjectGuard.directive(for: SubjectGuard.subject(of: question))
            + (ProcessInfo.processInfo.environment["ORE_COMPACT_SCENE"] == "1" ? AgentPrompt.compactParts : "")
        let effort = AgentEffort.choose(question: question, hasSpatialContext: !(spatialContext ?? "").isEmpty || !extraImages.isEmpty,
                                        explicit: ProcessInfo.processInfo.environment["ORE_CODEX_EFFORT"] ?? profile.effort)
        func onDelta(_ delta: String) {
            clock?.mark(.firstDelta)
            queue.noteDelta(at: ProcessInfo.processInfo.systemUptime - start)
            if let dump = ProcessInfo.processInfo.environment["ORE_AGENT_DUMP"] {
                // Debugging aid: append the model's raw output to the given file.
                if let handle = FileHandle(forWritingAtPath: dump) ?? { FileManager.default.createFile(atPath: dump, contents: nil); return FileHandle(forWritingAtPath: dump) }() {
                    handle.seekToEndOfFile(); handle.write(Data(delta.utf8)); try? handle.close()
                }
            }
            emit(parser.feed(delta))
        }
        do {
            clock?.mark(.modelStart)
            let decision: PrismRouter.Decision
            if let supplied { decision = supplied }
            else { decision = await plan(question, spatial: spatialContext != nil) }
            let instructions = decision.medium == .sketch ? AgentPrompt.sketchInstructions(canvas)
                : AgentPrompt.instructionsWithCatalog(canvas: canvas, profile: profile, question: question)
            var medium = decision.medium.map(PrismRouter.directive) ?? ""
            if decision.depth == .simple && decision.medium == .talk {
                medium += " Give the direct answer in a single short beat."
            }
            // Prism decides whether this is something to teach step by step; unsure, the wording decides.
            let teach = decision.teaches(question)
            let dissect = decision.needsDissect(question)
            let quickModel = server is SarvamProvider && decision.medium == .model3d && spatialContext == nil
                && referenceImages.isEmpty && !decision.needsPlanning(question)
            let override = ProcessInfo.processInfo.environment["ORE_CODEX_EFFORT"]
            let canModel = decision.medium == nil || decision.medium == .model3d
            if spatialContext == nil, canModel, let researcher = server as? ReferenceResearching, ReferenceResearch.shouldResearch(question: question) {
                let simple = quickModel || (decision.detail == .simple && !decision.needsPlanning(question))
                let images = Array(referenceImages.prefix(ReferenceResearch.maxImages))
                // Sarvam already receives the public reference with the drawing request.
                let grounded = server is SarvamProvider && images.isEmpty && ReferenceLookup.current?.image != nil
                let reference = simple || grounded ? nil : await researcher.research(question: question, images: images, budget: ReferenceResearch.budget)
                try Task.checkCancellation()
                // The screen goes along (when screen sharing is on in Settings), as the reference product does: the model sees
                // what the person is working on and what the drawing will sit over.
                try await server.ask(instructions: instructions,
                                     prompt: basePrompt + medium + AgentPrompt.stepTwo(said: [], reference: reference, explain: teach, dissect: dissect),
                                     attachments: screenshots.map(\.url) + extraImages, effort: override ?? (simple ? "low" : "medium"), onText: onDelta)
            } else {
                // A what-is question answered with a 3D model is explained like the reference does it (see AgentPrompt.explain). When
                // Prism is sure it is a 3D question the rule applies outright; unsure, the model still picks the medium ("what is love" talks).
                let explainRules = (teach ? AgentPrompt.explain : "") + (dissect ? AgentPrompt.dissect : "") + AgentPrompt.modelling
                let explain = spatialContext != nil || (!teach && !dissect) || (decision.medium != nil && decision.medium != .model3d) ? ""
                    : decision.medium == .model3d ? explainRules : "\n\nIF YOU ANSWER WITH A 3D MODEL (a physical thing):" + explainRules
                // A detailed subject to model gets thinking: without it a "what is" engine came out as eight plain cylinders.
                let modelling = decision.medium == .model3d || (decision.medium == nil && teach)
                let quickDiagram = decision.medium == .sketch && spatialContext == nil
                    && decision.detail != .detailed && PrismRouter.quickDiagram(question)
                let fast = decision.medium == .talk || quickDiagram || quickModel || (modelling && decision.detail == .simple && !decision.needsPlanning(question))
                let planned = modelling || decision.medium == .sketch
                let modelEffort = override ?? (fast ? "low" : (planned ? "medium" : effort))
                try await server.ask(instructions: instructions, prompt: basePrompt + medium + explain + (spatialContext == nil ? "" : AgentPrompt.spatialDrawing),
                                     attachments: screenshots.map(\.url) + extraImages,
                                     effort: modelEffort, onText: onDelta)
            }
        } catch {
            // Close already-started narration even when the server stopped partway through its marks.
            emit(parser.finish())
            throw error
        }
        emit(parser.finish())
        if let report = SubjectGuard.check(question: question, beats: finished), !report.ok {
            FileHandle.standardError.write(Data("subject guard: asked to draw \"\(report.subject)\" but the drawing never mentions \(report.missing.joined(separator: ", "))\n".utf8))
        }
        guard completedBeat else { throw CodexServerError.protocolError("the answer contained no usable beat") }
    }
}

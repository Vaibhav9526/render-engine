import Foundation

/// Sarvam Prism (`sarvam-prism`, `POST /v2/systemone`): a decision model that scores fixed choices in tens of milliseconds and
/// generates no text (₹4 per million input tokens). One call selects medium, modelling detail, teaching depth and view.
/// Each choice below 0.75 falls back independently. https://docs.sarvam.ai/api-reference/decisions/systemone
public enum PrismRouter {
    public enum Detail: String { case simple, detailed }
    public enum Medium: String, CaseIterable { case talk, point, model3d, sketch, card }
    /// learn: teach it step by step (what is, how does, why). simple: a quick direct answer.
    public enum Depth: String { case learn, simple }
    /// inside: the hidden inside or an internal process is the point (a dissected view). outside: only the outer shape matters.
    public enum View: String { case inside, outside }

    public struct Decision: Equatable {
        public var detail: Detail?
        public var medium: Medium?
        public var depth: Depth?
        public var view: View?
        /// Prism's call, or the words that always mean "show me the inside" when Prism is unsure.
        public func needsDissect(_ question: String) -> Bool {
            if depth == .simple && medium == .talk { return false }
            if let view { return view == .inside }
            let words = Set(SmallTalk.normalise(question).split(separator: " "))
            if !words.isDisjoint(with: ["engine", "gearbox", "motor"]), teaches(question) { return true }
            return !words.isDisjoint(with: ["respiration", "breathing", "digestion", "circulation", "lungs", "heart", "kidney", "brain",
                                           "stomach", "organ", "organs", "anatomy", "dissect", "dissected", "cutaway", "inside", "cell", "cells", "photosynthesis", "lung", "intestines", "kidneys"])
        }
        public func teaches(_ question: String) -> Bool {
            depth.map { $0 == .learn } ?? AgentPrompt.isExplain(question)
        }
        public func needsPlanning(_ question: String) -> Bool {
            let words = Set(SmallTalk.normalise(question).split(separator: " "))
            return detail == .detailed || !words.isDisjoint(with: ["precise", "detailed", "accurate", "dimensions", "cutaway", "dissect", "anatomy", "exploded", "mechanism", "internal"])
        }
        public var needsReference: Bool { (medium == nil || medium == .model3d) && detail != .simple }
        public init(detail: Detail? = nil, medium: Medium? = nil, depth: Depth? = nil, view: View? = nil) {
            self.detail = detail; self.medium = medium; self.depth = depth; self.view = view
        }
    }

    public static let detailChoices = [
        "simple": "A few basic shapes in obvious proportions draw it well: a ball, cup, box, book, plain table, cone, ring, pencil.",
        "detailed": "Getting it right needs planning: many parts that must connect, curved or organic outlines, exact proportions, or a specific real design (a guitar, carved chair, animal, engine, building, machine)."
    ]

    public static let depthChoices = [
        "learn": "Understanding a concept or cause. Definitions of things, why questions, explanations of how something works or happens, functions and comparisons. Even a short question about a concept counts.",
        "simple": "Greetings, thanks, a quick fact, time zone, name, number, calculation, conversion or a request just to draw or show an object without teaching."
    ]

    public static let viewChoices = [
        "inside": "A hidden structure or process: a cell, organs like a kidney, lungs or heart, respiration, digestion, circulation, leaf tissue, planetary layers or the mechanism inside an engine. Use a dissected view for internal biology or machinery.",
        "outside": "Visible shape or external action, like a chair, glass or lever. Also choose this when there is nothing physical to open, including conversation, facts, calculations and abstract topics."
    ]

    /// Checked against the live model on 26 questions (2026-12-12). "What is a four-stroke engine" went to talk while talk listed "a
    /// word's meaning"; "draw a microscope" and "draw an Arduino board" went to sketch while sketch listed "a drawing"; both fixed here.
    public static let mediumChoices = [
        "talk": "Nothing to show, only words: greetings, chit-chat, thanks, opinions and advice, yes or no, a date, a number, the meaning of a word.",
        "point": "About something on the person own screen right now: where is a button, where do I click, how do I do this here, what does this error on my screen mean.",
        "model3d": "When depth, construction or motion matters: a machine, engine, device, circuit board, tool, instrument, vehicle, building, house, organ, animal, plant, cell, planet, star, black hole; also what such a thing is or how it works.",
        "sketch": "An explicit sketch, pencil drawing or 2D diagram of any subject. Also flows, forces, cycles, interactions or abstract relationships: software, networks, protocols, money, maths, a process, a flowchart, a timeline, a map or route; or a portrait of a person or a face.",
        "card": "A list of facts: specifications, pros and cons, steps to follow, a quiz."
    ]

    public static func requestedMedium(_ question: String) -> Medium? {
        let text = SmallTalk.normalise(question)
        let words = Set(text.split(separator: " "))
        if ["just talk", "no drawing", "without drawing", "words only", "don't draw", "do not draw"].contains(where: text.contains) { return .talk }
        let visual = !words.isDisjoint(with: ["show", "draw", "sketch", "build", "make", "create", "render", "illustrate", "give"])
        if (visual && words.contains("3d")) || text.contains("in 3d") || text.contains("three d model") { return .model3d }
        guard visual || text.contains("in 2d") || text.hasPrefix("diagram ") || text.hasPrefix("portrait ") else { return nil }
        if !words.isDisjoint(with: ["sketch", "2d", "diagram", "flowchart", "schematic", "portrait"]) { return .sketch }
        return nil
    }

    private static let processWords: Set<Substring> = ["flow", "flows", "cycle", "route", "protocol", "requests", "request", "algorithm", "timeline", "graph", "refraction", "diffusion", "photosynthesis"]

    public static func quickDiagram(_ question: String) -> Bool {
        let words = Set(SmallTalk.normalise(question).split(separator: " "))
        guard words.isDisjoint(with: ["detailed", "precise", "portrait", "anatomy", "realistic"]) else { return false }
        return !words.isDisjoint(with: processWords) || !words.isDisjoint(with: ["flowchart", "timeline", "sequence"])
    }

    public static func resolve(_ question: String, predicted: Medium?, spatial: Bool, dissect: Bool = false) -> Medium? {
        if let requested = requestedMedium(question) { return requested }
        if spatial { return nil }
        if MediumGuard.isTalkOnly(question) { return .talk }
        if dissect { return .model3d }
        let text = SmallTalk.normalise(question)
        let words = Set(text.split(separator: " "))
        let explain = ["how ", "why ", "explain ", "walk me through ", "what happens"].contains(where: text.hasPrefix)
        if explain && !words.isDisjoint(with: processWords) { return .sketch }
        if explain && !words.isDisjoint(with: ["mechanism", "gears", "piston", "gearbox", "anatomy", "cutaway"]) && (predicted == nil || predicted == .talk) { return .model3d }
        // Leave ambiguous explanations to DeepSeek instead of locking them into a verbal reply.
        if explain && predicted == .talk { return nil }
        return predicted
    }

    public static func directive(_ medium: Medium) -> String {
        switch medium {
        case .talk: return "\n\nMEDIUM (decided): TALK. Answer in words only; every beat has \"marks\":[] (suggest marks in the last beat are fine)."
        case .point: return "\n\nMEDIUM (decided): POINT at the real thing on the screenshot ([POINT] tag plus one ring, capsule or underline and a short tag)."
        case .model3d: return "\n\nMEDIUM (decided): 3D MODEL. Use a single stageID. Build every requested component before labelling it. First beat: supports only. Later beats: add new stage3d parts alongside their label3d. For centred joints ALWAYS use attach instead of estimating pos, e.g. after a part named hub: {\"kind\":\"cyl\",\"name\":\"axle\",\"axis\":\"x\",\"r\":0.1,\"h\":1,\"attach\":\"hub:right\",\"mat\":\"chrome\"}. Check dimensions, contacts and axes."
        case .sketch: return "\n\nMEDIUM (decided): 2D SKETCH with pen marks, no stage3d. Start drawing in beat one. For an object, trace its silhouette with a smooth curve, then add colored regions (closed curves with tint), fine interior contours and short text labels outside the silhouette with thin leaders. Leave 40 points between labels and 60 points at canvas edges. For a process, draw the entities once and connect their edges. Use curved paths for cycles and axes for graphs. For a return trip reuse the original endpoint. Introduce one feature per sentence and say its name as you draw it."
        case .card: return "\n\nMEDIUM (decided): INFO CARD."
        }
    }

    public static func request(question: String, key: String, baseURL: String = SarvamConfig.defaultBaseURL) throws -> URLRequest {
        guard let url = URL(string: baseURL + "/systemone") else { throw SarvamError.badRequest("bad base URL") }
        let body: [String: Any] = [
            "model": "sarvam-prism",
            "state": question,
            "questions": [
                "medium": ["type": "choice", "criteria": mediumChoices,
                           "instructions": "A voice assistant that can talk, point at the screen, show a 3D model or draw a flat sketch was asked this. Which medium helps the person most? Choose by what needs explaining. Use 3D for shape, internal parts or mechanical motion. Prefer sketch for relationships, cycles, paths, forces, graphs and sequences even with physical participants. Facts and advice can be spoken."],
                "detail": ["type": "choice", "criteria": detailChoices,
                           "instructions": "If this is drawn as a labelled 3D figure, how much planning does an accurate model of the subject need?"],
                "depth": ["type": "choice", "criteria": depthChoices,
                          "instructions": "Does this person want to learn how or why something works, or just a quick direct answer?"],
                "view": ["type": "choice", "criteria": viewChoices,
                         "instructions": "If this is shown as a 3D model, must the viewer see inside it (a dissected or cut-open view), or is the outside enough?"]
            ]
        ]
        var request = URLRequest(url: url, timeoutInterval: 1.5)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "api-subscription-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Each answer only when Prism is sure (probability 0.75 or more).
    public static func parse(_ data: Data) -> Decision {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = object["answers"] as? [String: Any] else { return Decision() }
        func sure(_ id: String) -> String? {
            guard let answer = answers[id] as? [String: Any], let choice = answer["choice"] as? String,
                  let p = (answer["probabilities"] as? [String: Any])?[choice] as? Double, p >= 0.75 else { return nil }
            return choice
        }
        return Decision(detail: sure("detail").flatMap(Detail.init), medium: sure("medium").flatMap(Medium.init),
                        depth: sure("depth").flatMap(Depth.init), view: sure("view").flatMap(View.init))
    }

    /// An empty decision on any failure, after 1.5 seconds at most: the caller keeps its defaults.
    public static func decide(question: String, key: String?, session: URLSession = .shared) async -> Decision {
        guard ProcessInfo.processInfo.environment["ORE_PRISM"] != "0", let key, let request = try? request(question: question, key: key) else { return Decision() }
        let start = ProcessInfo.processInfo.systemUptime
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else {
            FileHandle.standardError.write(Data("prism: no decision (request failed); using the default\n".utf8))
            return Decision()
        }
        let decision = parse(data)
        FileHandle.standardError.write(Data(String(format: "prism: medium %@, detail %@, depth %@, view %@ in %.0f ms\n", decision.medium?.rawValue ?? "unsure",
                                                    decision.detail?.rawValue ?? "unsure", decision.depth?.rawValue ?? "unsure",
                                                    decision.view?.rawValue ?? "unsure", (ProcessInfo.processInfo.systemUptime - start) * 1000).utf8))
        return decision
    }
}

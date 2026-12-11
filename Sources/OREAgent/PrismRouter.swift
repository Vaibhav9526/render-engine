import Foundation

/// Sarvam Prism (`sarvam-prism`, `POST /v2/systemone`): a decision model that scores fixed choices in tens of milliseconds and
/// generates no text (₹4 per million input tokens). Before the answer it decides two things in one call: which medium answers the
/// question best (talk, point at the screen, a 3D model, a 2D sketch or an info card), and whether a subject to model is simple
/// (drawn well without thinking or the reference lookup) or detailed. Only sure answers (probability 0.75 or more) are used; an
/// unsure one leaves the choice to the drawing model. https://docs.sarvam.ai/api-reference/decisions/systemone
public enum PrismRouter {
    public enum Detail: String { case simple, detailed }
    public enum Medium: String, CaseIterable { case talk, point, model3d, sketch, card }

    public struct Decision: Equatable {
        public var detail: Detail?
        public var medium: Medium?
        public init(detail: Detail? = nil, medium: Medium? = nil) { self.detail = detail; self.medium = medium }
    }

    public static let detailChoices = [
        "simple": "A few basic shapes in obvious proportions draw it well: a ball, cup, box, book, plain table, cone, ring, pencil.",
        "detailed": "Getting it right needs planning: many parts that must connect, curved or organic outlines, exact proportions, or a specific real design (a guitar, carved chair, animal, engine, building, machine)."
    ]

    /// Checked against the live model on 26 questions (2026-12-12). "What is a four-stroke engine" went to talk while talk listed "a
    /// word's meaning"; "draw a microscope" and "draw an Arduino board" went to sketch while sketch listed "a drawing"; both fixed here.
    public static let mediumChoices = [
        "talk": "Nothing to show, only words: greetings, chit-chat, thanks, opinions and advice, yes or no, a date, a number, the meaning of a word.",
        "point": "About something on the person own screen right now: where is a button, where do I click, how do I do this here, what does this error on my screen mean.",
        "model3d": "Any physical object, even when the person says draw or sketch: a machine, engine, device, circuit board, tool, instrument, vehicle, building, house, organ, animal, plant, cell, planet, star, black hole; also what such a thing is or how it works.",
        "sketch": "Something with no physical shape, drawn flat with boxes and arrows: software, networks, protocols, money, maths, a process, a flowchart, a timeline, a map or route; or a portrait of a person or a face.",
        "card": "A list of facts: specifications, pros and cons, steps to follow, a quiz."
    ]

    /// What the prompt says once Prism is sure of the medium.
    public static func directive(_ medium: Medium) -> String {
        switch medium {
        case .talk: return "\n\nMEDIUM (decided): TALK. Answer in words only; every beat has \"marks\":[] (suggest marks in the last beat are fine)."
        case .point: return "\n\nMEDIUM (decided): POINT at the real thing on the screenshot ([POINT] tag plus one ring, capsule or underline and a short tag)."
        case .model3d: return "\n\nMEDIUM (decided): 3D MODEL. One stage3d with real parts."
        case .sketch: return "\n\nMEDIUM (decided): 2D SKETCH with pen marks, no stage3d."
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
                           "instructions": "A voice assistant that can talk, point at the screen, show a 3D model or draw a flat sketch was asked this. Which medium helps the person most? Physical objects are shown as 3D models even when the person says draw."],
                "detail": ["type": "choice", "criteria": detailChoices,
                           "instructions": "If this is drawn as a labelled 3D figure, how much planning does an accurate model of the subject need?"]
            ]
        ]
        var request = URLRequest(url: url, timeoutInterval: 3)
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
        return Decision(detail: sure("detail").flatMap(Detail.init), medium: sure("medium").flatMap(Medium.init))
    }

    /// An empty decision on any failure, after 3 seconds at most: the caller keeps its defaults.
    public static func decide(question: String, key: String?, session: URLSession = .shared) async -> Decision {
        guard ProcessInfo.processInfo.environment["ORE_PRISM"] != "0", let key, let request = try? request(question: question, key: key) else { return Decision() }
        let start = ProcessInfo.processInfo.systemUptime
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else {
            FileHandle.standardError.write(Data("prism: no decision (request failed); using the default\n".utf8))
            return Decision()
        }
        let decision = parse(data)
        FileHandle.standardError.write(Data(String(format: "prism: medium %@, detail %@ in %.0f ms\n", decision.medium?.rawValue ?? "unsure",
                                                    decision.detail?.rawValue ?? "unsure", (ProcessInfo.processInfo.systemUptime - start) * 1000).utf8))
        return decision
    }
}

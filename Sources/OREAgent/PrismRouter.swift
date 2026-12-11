import Foundation

/// Sarvam Prism (`sarvam-prism`, `POST /v2/systemone`): a decision model that scores fixed choices in tens of milliseconds and
/// generates no text (₹4 per million input tokens). ORE asks it one thing before drawing: is the subject simple enough to draw
/// well without thinking and without the reference lookup? A simple subject then draws in a few seconds; a detailed one gets the
/// lookup and thinking. https://docs.sarvam.ai/api-reference/decisions/systemone
public enum PrismRouter {
    public enum Detail: String { case simple, detailed }

    public static let choices = [
        "simple": "A few basic shapes in obvious proportions draw it well: a ball, cup, box, book, plain table, cone, ring, pencil.",
        "detailed": "Getting it right needs planning: many parts that must connect, curved or organic outlines, exact proportions, or a specific real design (a guitar, carved chair, animal, engine, building, machine)."
    ]

    public static func request(question: String, key: String, baseURL: String = SarvamConfig.defaultBaseURL) throws -> URLRequest {
        guard let url = URL(string: baseURL + "/systemone") else { throw SarvamError.badRequest("bad base URL") }
        let body: [String: Any] = [
            "model": "sarvam-prism",
            "state": question,
            "questions": ["detail": ["type": "choice", "criteria": choices,
                                     "instructions": "The person asked an assistant to draw or model this as a labelled 3D figure. How much planning does an accurate model of the subject need?"]]
        ]
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "api-subscription-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// The chosen level, only when Prism is sure (probability 0.75 or more): an unsure answer keeps the default (detailed).
    public static func parse(_ data: Data) -> (detail: Detail, probability: Double)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answer = (object["answers"] as? [String: Any])?["detail"] as? [String: Any],
              let choice = answer["choice"] as? String, let detail = Detail(rawValue: choice),
              let probability = (answer["probabilities"] as? [String: Any])?[choice] as? Double, probability >= 0.75 else { return nil }
        return (detail, probability)
    }

    /// nil on any failure, after 3 seconds at most: the caller keeps its default.
    public static func decide(question: String, key: String?, session: URLSession = .shared) async -> Detail? {
        guard ProcessInfo.processInfo.environment["ORE_PRISM"] != "0", let key, let request = try? request(question: question, key: key) else { return nil }
        let start = ProcessInfo.processInfo.systemUptime
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else {
            FileHandle.standardError.write(Data("prism: no decision (request failed); using the default\n".utf8))
            return nil
        }
        let result = parse(data)
        FileHandle.standardError.write(Data(String(format: "prism: %@ in %.0f ms\n", result.map { "\($0.detail.rawValue) (\(String(format: "%.2f", $0.probability)))" } ?? "unsure", (ProcessInfo.processInfo.systemUptime - start) * 1000).utf8))
        return result?.detail
    }
}

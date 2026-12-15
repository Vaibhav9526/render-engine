import Foundation

/// Clicky looks at a real photo of the thing before it builds it. This does the same for a visual question ("show the Colosseum in
/// 3D"): the best Wikipedia article for the subject gives a photo and a short description, both handed to the model so the
/// shape, parts and proportions come from the real object. Public pages only; the question's subject words are the only thing sent.
public struct Reference {
    public let title: String
    public let summary: String
    public let image: URL?   // a local jpeg
    /// One line under the title ("Amphitheatre in Rome"), for the photo card.
    public let subtitle: String
}

public enum ReferenceLookup {
    static let visualIntent = try! NSRegularExpression(pattern: "\\b(show|draw|3d|model|render|build|built|look|looks|sketch|diagram|work|works|structure|inside|dissect)\\b", options: .caseInsensitive)
    static let filler: Set<String> = ["show", "me", "the", "a", "an", "in", "3d", "draw", "how", "does", "do", "is", "was", "it", "work", "works",
                                      "explain", "and", "of", "to", "step", "by", "model", "render", "build", "built", "can", "you", "please",
                                      "what", "looks", "like", "2d", "color", "colour", "with", "cutaway", "labels", "for", "this", "that", "inside", "structure", "diagram", "sketch", "make", "some", "actually",
                                      "tell", "help", "understand", "about", "are", "what's", "whats", "i", "want", "know", "could", "would"]

    /// The subject words of a question, or nil when it is not a visual question.
    public static func subject(of question: String) -> String? {
        let range = NSRange(question.startIndex..., in: question)
        // "What is a gyratory crusher?" is visual too: it is answered with a model, so it gets the photo and the reference.
        guard visualIntent.firstMatch(in: question, range: range) != nil || AgentPrompt.isExplain(question) else { return nil }
        let subject = question.lowercased().components(separatedBy: ", label ").first ?? question
        let kept = subject.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init).filter { !filler.contains($0) }
        return kept.isEmpty ? nil : kept.prefix(5).joined(separator: " ")
    }

    private static let cache = NSCache<NSString, Box>()
    private final class Box { let value: Reference?; init(_ v: Reference?) { value = v } }

    /// The turn asks twice (the app for the photo card, the provider for the model); the second call reuses the first answer.
    public static func fetch(for question: String, timeout: TimeInterval = 1.5) async -> Reference? {
        var found: Reference?
        if ProcessInfo.processInfo.environment["ORE_NO_REFERENCES"] == nil, let subject = subject(of: question) {
            if let hit = cache.object(forKey: subject as NSString) { found = hit.value } else {
                found = await lookup(subject, timeout)
                if let found { cache.setObject(Box(found), forKey: subject as NSString) }
            }
        }
        remember(found)
        return found
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var latest: Reference?
    private static func remember(_ reference: Reference?) { lock.lock(); latest = reference; lock.unlock() }
    /// The reference for the question being answered now: the provider reads it, since it only sees the whole prompt.
    public static var current: Reference? { lock.lock(); defer { lock.unlock() }; return latest }

    private static func lookup(_ subject: String, _ timeout: TimeInterval) async -> Reference? {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var search = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        search.queryItems = [.init(name: "action", value: "query"), .init(name: "list", value: "search"), .init(name: "srsearch", value: subject),
                             .init(name: "srlimit", value: "1"), .init(name: "format", value: "json")]
        guard let hit = await json(search.url, deadline)?["query"] as? [String: Any],
              let title = ((hit["search"] as? [[String: Any]])?.first?["title"]) as? String,
              let encoded = title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let page = await json(URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(encoded)"), deadline) else { return nil }
        // A match must share a word with the subject ("colosseum" -> "Colosseum"), or it is some other article.
        let wanted = Set(subject.split(separator: " ").map { $0.lowercased() })
        let got = Set(title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        guard !wanted.isDisjoint(with: got), (page["type"] as? String) != "disambiguation" else { return nil }
        let summary = (page["extract"] as? String) ?? ""
        let subtitle = (page["description"] as? String) ?? ""
        var local: URL?
        if var picture = (page["thumbnail"] as? [String: Any])?["source"] as? String {
            // The thumbnail is 320 px wide; ask for a size the model can read.
            picture = picture.replacingOccurrences(of: "/320px-", with: "/800px-")
            if let url = URL(string: picture), let (data, response) = await fetch(url, deadline),
               (response as? HTTPURLResponse)?.statusCode == 200, data.count > 2_000 {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("ore-reference-\(UUID().uuidString).jpg")
                if (try? data.write(to: file)) != nil { local = file }
            }
        }
        FileHandle.standardError.write(Data("reference: \"\(subject)\" -> Wikipedia \"\(title)\"\(local == nil ? ", no photo" : ", photo attached")\n".utf8))
        return Reference(title: title, summary: summary, image: local, subtitle: subtitle)
    }

    private static let session = URLSession(configuration: .ephemeral)

    private static func fetch(_ url: URL, _ deadline: TimeInterval) async -> (Data, URLResponse)? {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0, !Task.isCancelled else { return nil }
        return try? await session.data(for: URLRequest(url: url, timeoutInterval: remaining))
    }

    private static func json(_ url: URL?, _ deadline: TimeInterval) async -> [String: Any]? {
        guard let url, let (data, _) = await fetch(url, deadline) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

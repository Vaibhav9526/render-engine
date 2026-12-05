import Foundation

/// One verified, high-scoring answer for a class of object, used as a few-shot example in the prompt.
public struct Exemplar: Equatable {
    public var id: String
    public var kind: String
    public var keywords: [String]
    public var question: String
    /// The answer as JSON Lines text (say first).
    public var answer: String
}

/// Reads `exemplars/*.jsonl`. Each file holds one or more exemplars. An exemplar starts with a header line
/// `{"exemplar":{"id":..,"class":..,"keywords":[..],"question":..}}` and runs to the next header; the lines in between are the
/// answer's beats exactly as the model should write them.
public enum ExemplarStore {
    public static func parse(_ text: String) -> [Exemplar] {
        var result: [Exemplar] = []
        var header: (id: String, kind: String, keywords: [String], question: String)?
        var body: [String] = []
        func flush() {
            if let header, !body.isEmpty {
                result.append(Exemplar(id: header.id, kind: header.kind, keywords: header.keywords, question: header.question,
                                       answer: body.joined(separator: "\n")))
            }
            body = []
        }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if let data = line.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let head = object["exemplar"] as? [String: Any] {
                flush()
                header = (head["id"] as? String ?? "exemplar-\(result.count + 1)", head["class"] as? String ?? "",
                          (head["keywords"] as? [String] ?? []).map { $0.lowercased() }, head["question"] as? String ?? "")
            } else if header != nil {
                body.append(line)
            }
        }
        flush()
        return result
    }

    public static func load(directory: URL?) -> [Exemplar] {
        guard let directory else { return [] }
        let folder = directory.appendingPathComponent("exemplars", isDirectory: true)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".jsonl") }.sorted()
        return files.flatMap { name in
            ((try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)).map(parse)) ?? []
        }
    }

    /// Keyword retrieval: an exemplar scores one point per keyword found in the question (two for the class name), highest first,
    /// ties by id. Exemplars scoring nothing are never returned. At most `limit` (never above `ProviderProfile.maxExemplars`).
    public static func select(question: String, from store: [Exemplar], limit: Int, excluding: Set<String> = []) -> [Exemplar] {
        let text = question.lowercased()
        let scored = store.filter { !excluding.contains($0.id) }.compactMap { e -> (Exemplar, Int)? in
            var score = e.keywords.filter { !$0.isEmpty && text.contains($0) }.count
            if !e.kind.isEmpty, text.contains(e.kind.lowercased()) { score += 2 }
            return score > 0 ? (e, score) : nil
        }
        let ranked = scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }
        return Array(ranked.prefix(min(max(limit, 0), ProviderProfile.maxExemplars)).map(\.0))
    }
}

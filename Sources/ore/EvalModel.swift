import Foundation

// The held-out suite: ten objects the project has never shown a model, each with a reference checklist written by hand.
// See docs/evaluation.md. Nothing in here calls a model.

struct EvalPart: Codable, Equatable {
    var name: String
    var synonyms: [String] = []
    /// Every phrase that counts as this part, lowercased.
    var phrases: [String] { ([name] + synonyms).map { $0.lowercased() } }

    private enum CodingKeys: String, CodingKey { case name, synonyms }
    init(name: String, synonyms: [String] = []) { self.name = name; self.synonyms = synonyms }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        synonyms = (try? c.decodeIfPresent([String].self, forKey: .synonyms)) ?? []
    }
}

/// "a rel b": above, below, inside, touches, leftOf, rightOf. Axes: x right, y up, z toward the viewer.
struct EvalRelation: Codable, Equatable {
    var a: String
    var rel: String
    var b: String
}

/// ratio of a's dimension to b's. `a` or `b` may be "*" for the whole model. dim: width (x), height (y), depth (z), length (longer of x and z).
struct EvalProportion: Codable, Equatable {
    var a: String
    var b: String
    var dim: String
    var ratio: Double
    var tol: Double
}

/// A fact the narration must cover: every group must be hit by at least one of its alternatives.
struct EvalFact: Codable, Equatable {
    var text: String
    var terms: [[String]]
}

struct EvalObject: Codable, Equatable {
    var id: String
    var title: String
    var question: String
    var parts: [EvalPart]
    var optionalParts: [EvalPart] = []
    var relations: [EvalRelation] = []
    var proportions: [EvalProportion] = []
    var forbidden: [EvalPart] = []
    var facts: [EvalFact] = []
    var minLabels = 4

    private enum CodingKeys: String, CodingKey { case id, title, question, parts, optionalParts, relations, proportions, forbidden, facts, minLabels }
    init(id: String, title: String, question: String, parts: [EvalPart], optionalParts: [EvalPart] = [], relations: [EvalRelation] = [],
         proportions: [EvalProportion] = [], forbidden: [EvalPart] = [], facts: [EvalFact] = [], minLabels: Int = 4) {
        self.id = id; self.title = title; self.question = question; self.parts = parts; self.optionalParts = optionalParts
        self.relations = relations; self.proportions = proportions; self.forbidden = forbidden; self.facts = facts; self.minLabels = minLabels
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        question = try c.decode(String.self, forKey: .question)
        parts = try c.decode([EvalPart].self, forKey: .parts)
        optionalParts = (try? c.decodeIfPresent([EvalPart].self, forKey: .optionalParts)) ?? []
        relations = (try? c.decodeIfPresent([EvalRelation].self, forKey: .relations)) ?? []
        proportions = (try? c.decodeIfPresent([EvalProportion].self, forKey: .proportions)) ?? []
        forbidden = (try? c.decodeIfPresent([EvalPart].self, forKey: .forbidden)) ?? []
        facts = (try? c.decodeIfPresent([EvalFact].self, forKey: .facts)) ?? []
        minLabels = (try? c.decodeIfPresent(Int.self, forKey: .minLabels)) ?? 4
    }

    /// Number of checklist items: one per part, relation, proportion, forbidden part and fact, plus the label minimum.
    var itemCount: Int { parts.count + relations.count + proportions.count + forbidden.count + facts.count + 1 }
}

struct EvalSuite: Codable, Equatable {
    var version: Int
    var objects: [EvalObject]
}

enum EvalFiles {
    /// The folder with suite.json, fake/, exemplars/ and profiles/: ORE_EVAL_DIR, ./Samples/eval, or found above the executable.
    static func directory() -> URL? {
        let environment = ProcessInfo.processInfo.environment
        if let dir = ProviderProfileLocator.explicit(environment) { return dir }
        var candidates = [URL(fileURLWithPath: FileManager.default.currentDirectoryPath)]
        var up = URL(fileURLWithPath: CommandLine.arguments.first ?? "").resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<5 { candidates.append(up); up = up.deletingLastPathComponent() }
        for base in candidates {
            let dir = base.appendingPathComponent("Samples/eval", isDirectory: true)
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("suite.json").path) { return dir }
        }
        return nil
    }

    static func loadSuite(_ spec: String) throws -> EvalSuite {
        let url: URL
        if spec == "builtin" {
            guard let dir = directory() else { throw EvalError("Samples/eval/suite.json not found (run from the repo root or set ORE_EVAL_DIR)") }
            url = dir.appendingPathComponent("suite.json")
        } else { url = URL(fileURLWithPath: spec) }
        let suite = try JSONDecoder().decode(EvalSuite.self, from: Data(contentsOf: url))
        return suite
    }
}

enum ProviderProfileLocator {
    static func explicit(_ environment: [String: String]) -> URL? {
        guard let path = environment["ORE_EVAL_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

struct EvalError: Error, CustomStringConvertible {
    var description: String
    init(_ d: String) { description = d }
}

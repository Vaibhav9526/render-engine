import Foundation

/// One part of the compact scene language (docs/compact-scene.md): kind, name, sizes and one relation to another part, in a short
/// line instead of a JSON object with coordinates. `StageSolver` turns a list of these into positioned `StagePartMotion`s.
public struct CompactPart: Equatable {
    public struct Relation: Equatable {
        public var kind: String      // on, under, inside, around, attach
        public var target: String
        public var side: String?
    }

    public static let relations: Set<String> = ["on", "under", "inside", "around", "attach"]

    public var kind: String
    public var name: String
    public var numbers: [String: Double] = [:]
    public var strings: [String: String] = [:]
    public var lists: [String: [[Double]]] = [:]
    public var relation: Relation?
    public var offset: [Double]?
    public var at: [Double]?
    public var step: Int?

    /// `"arcade facade r=9.5 h=3 n=80 on=ground @1"` -> a part, or nil with the reason it could not be read.
    public static func parse(_ line: String) -> (part: CompactPart?, problem: String?) {
        let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2, tokens[0].first?.isLetter == true, !tokens[1].contains("=") else {
            return (nil, "a part needs a kind and a name: \"\(line.prefix(60))\"")
        }
        var part = CompactPart(kind: tokens[0].lowercased(), name: tokens[1])
        for token in tokens.dropFirst(2) {
            if token.hasPrefix("@") {
                guard let k = Int(token.dropFirst()), k >= 0 else { return (nil, "bad step \(token) in \(part.name)") }
                part.step = k
                continue
            }
            let pair = token.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else { return (nil, "expected key=value, got \(token) in \(part.name)") }
            let (key, value) = (pair[0], pair[1])
            if relations.contains(key) {
                guard part.relation == nil else { return (nil, "\(part.name) has more than one relation") }
                let target = value.split(separator: ":", maxSplits: 1).map(String.init)
                part.relation = Relation(kind: key, target: target[0], side: target.count > 1 ? target[1] : nil)
            } else if key == "at" || key == "offset" {
                let values = value.split(separator: ",").compactMap { Double($0) }
                guard values.count == (key == "at" ? 3 : 2), values.allSatisfy(\.isFinite) else { return (nil, "bad \(key)=\(value) in \(part.name)") }
                if key == "at" { part.at = values } else { part.offset = values }
            } else if value.contains(";") || (value.contains(",") && Double(value) == nil && value.first.map({ $0.isNumber || $0 == "-" }) == true) {
                // A list of points: "0,0;2,0;2,1".
                let points = value.split(separator: ";").map { $0.split(separator: ",").compactMap { Double($0) } }
                guard points.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isFinite) }) else { return (nil, "bad list \(key) in \(part.name)") }
                part.lists[key] = points
            } else if let number = Double(value) {
                guard number.isFinite else { return (nil, "bad number \(key) in \(part.name)") }
                part.numbers[key] = number
            } else {
                part.strings[key] = value
            }
        }
        if part.relation != nil, part.at != nil { return (nil, "\(part.name) has both a relation and at=") }
        return (part, nil)
    }
}

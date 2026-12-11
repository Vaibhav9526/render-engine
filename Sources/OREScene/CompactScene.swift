import Foundation

/// Compact stage parts (strings, docs/compact-scene.md) -> positioned parts: parse each line, then solve the relations.
public enum CompactScene {
    public static func parts(from lines: [String]) -> (parts: [StagePartMotion], warnings: [String]) {
        var parsed: [CompactPart] = [], warnings: [String] = []
        for line in lines {
            let (part, problem) = CompactPart.parse(line)
            if let part { parsed.append(part) } else if let problem { warnings.append(problem) }
        }
        let solved = StageSolver.solve(parsed)
        return (solved.parts, warnings + solved.warnings)
    }
}

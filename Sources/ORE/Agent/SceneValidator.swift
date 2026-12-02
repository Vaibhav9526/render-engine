import Foundation

public enum SceneParseError: Error, CustomStringConvertible {
    case noJSON
    case invalid(String)
    case empty

    public var description: String {
        switch self {
        case .noJSON: return "model reply contained no JSON object"
        case .invalid(let s): return "scene JSON did not decode: \(s)"
        case .empty: return "scene had no usable beats"
        }
    }
}

/// Turns raw model text into a safe `Scene`: strips fences, decodes, drops unknown marks, clamps to the canvas.
public enum SceneValidator {
    static let kinds: Set<String> = ["text", "line", "underline", "curve", "circle", "ellipse", "rect", "highlight", "arrow", "card", "fill", "dot", "stage3d", "label3d", "pose", "move", "spin", "bob", "orbit", "path", "pulse", "camera", "tick3d"]
    static let parts: Set<String> = ["box", "sphere", "cylinder", "cone", "torus", "gear",
                                     "roundedbox", "capsule", "hemisphere", "frustum", "spring", "pipe", "piston", "valve", "vase"]

    public static func extractJSON(_ text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0, inString = false, escaped = false
        var i = start
        while i < text.endIndex {
            let c = text[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0 { return String(text[start...i]) }
            }
            i = text.index(after: i)
        }
        return nil
    }

    public static func parse(_ text: String, canvas: SIMD2<Float>) throws -> Scene {
        guard let json = extractJSON(text) else { throw SceneParseError.noJSON }
        var scene: Scene
        do { scene = try JSONDecoder().decode(Scene.self, from: Data(json.utf8)) } catch { throw SceneParseError.invalid("\(error)") }
        scene.canvas = [Double(canvas.x), Double(canvas.y)]
        scene.beats = scene.beats.compactMap { clean($0, canvas: canvas) }
        guard !scene.beats.isEmpty else { throw SceneParseError.empty }
        return scene
    }

    public static func clean(_ beat: Beat, canvas: SIMD2<Float>) -> Beat? {
        let say = beat.say.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !say.isEmpty else { return nil }
        let maxX = Double(canvas.x), maxY = Double(canvas.y)
        func clampPt(_ p: [Double]) -> [Double] {
            p.count >= 2 ? [min(max(p[0], 0), maxX), min(max(p[1], 0), maxY)] : p
        }
        let wordCount = say.split(whereSeparator: { $0.isWhitespace }).count
        var marks: [Mark] = []
        for var m in beat.marks where kinds.contains(m.do) {
            m.pts = m.pts?.map(clampPt).filter { $0.count == 2 }
            m.at = m.at.map(clampPt)
            if m.pts != nil, (m.pts?.count ?? 0) < 2 { continue }
            if let r = m.rect, r.count == 4 {
                let x = min(max(r[0], 0), maxX), y = min(max(r[1], 0), maxY)
                m.rect = [x, y, min(r[2], maxX - x), min(r[3], maxY - y)]
            }
            m.parts = m.parts?.filter { parts.contains($0.kind) }
            if let n = m.atWord { m.atWord = min(max(n, 0), max(wordCount - 1, 0)) }
            m.size = m.size.map { min(max($0, 1), 80) }
            switch m.do {
            case "text": if (m.text ?? "").isEmpty || m.at == nil { continue }
            case "circle", "ellipse", "rect", "highlight": if m.at == nil { continue }
            case "stage3d": if m.rect == nil || (m.parts ?? []).isEmpty { continue }
            default: break
            }
            marks.append(m)
        }
        return Beat(say: say, marks: marks)
    }
}

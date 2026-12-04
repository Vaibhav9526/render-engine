import Foundation

/// How hard the model thinks about a question. Simple chat starts speaking sooner at "low"; a question that needs real
/// understanding (it refers to the screen, wants a picture or a 3D model, is long, or carries a pointed-at spot) gets "medium".
/// An explicit ORE_CODEX_EFFORT always wins.
public enum AgentEffort {
    private static let visual = ["3d", "draw", "show me", "diagram", "model", "sketch", "illustrate", "chart", "graph", "animate",
                                 "explain how", "how does", "how do"]
    private static let onScreen = ["this", "that", "these", "those", "here", "there", "screen", "button", "menu", "error", "window", "page"]

    public static func choose(question: String, hasSpatialContext: Bool, explicit: String? = nil) -> String {
        if let explicit, !explicit.isEmpty { return explicit }
        if hasSpatialContext { return "medium" }
        let text = question.lowercased()
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if words.count > 14 { return "medium" }
        if visual.contains(where: { text.contains($0) }) { return "medium" }
        if words.contains(where: { onScreen.contains($0) }) { return "medium" }
        return "low"
    }
}

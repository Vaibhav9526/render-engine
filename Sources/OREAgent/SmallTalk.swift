import Foundation

/// Greetings and thanks need no model and no screenshot. Waiting about 5 s for the model to say "hi" while it described the
/// person's screen was the slowest, worst answer in the app, so these get a fixed friendly line at once.
public enum SmallTalk {
    private static let greetings: Set<String> = ["hello", "hi", "hey", "hey there", "hello there", "hi there", "yo", "hola",
                                                  "good morning", "good afternoon", "good evening", "hey buddy", "hello buddy",
                                                  "hello ore", "hi ore", "hey ore", "hello clicky", "hi clicky", "hey clicky"]
    private static let thanks: Set<String> = ["thanks", "thank you", "thanks a lot", "thank you so much", "thanks buddy", "cheers"]
    private static let status: Set<String> = ["how are you", "how are you doing", "hello how are you", "hi how are you", "hey how are you",
                                              "how's it going", "hows it going", "what's up", "whats up", "sup"]
    private static let greetingReplies = ["Hey! What can I help you with today?", "Hi there! What shall we look at?",
                                          "Hello! Ask me anything, or point at something."]
    private static let thanksReplies = ["Anytime! Ask me whenever you like.", "Happy to help!"]
    private static let statusReplies = ["Doing great, thanks! What can I help with?", "All good here! What are you working on?"]

    static func normalise(_ question: String) -> String {
        question.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).joined(separator: " ")
    }

    /// The fixed reply for a plain greeting, thanks or "how are you", or nil for anything else. `pick` chooses among variants.
    public static func reply(to question: String, pick: (Int) -> Int = { Int.random(in: 0..<$0) }) -> String? {
        let text = normalise(question)
        guard !text.isEmpty else { return nil }
        let pool: [String]
        if greetings.contains(text) { pool = greetingReplies }
        else if thanks.contains(text) { pool = thanksReplies }
        else if status.contains(text) { pool = statusReplies }
        else { return nil }
        return pool[min(max(0, pick(pool.count)), pool.count - 1)]
    }

    /// The reply as the beat line the parser expects.
    public static func beatLine(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "{\"say\":\"\(escaped)\",\"marks\":[]}\n"
    }
}

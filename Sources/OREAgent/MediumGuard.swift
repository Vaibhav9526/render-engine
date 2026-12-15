import Foundation
import OREScene

/// Opinions, advice and jokes have nothing to see. The model sometimes draws for them anyway; this drops its drawing marks so the
/// answer is speech only (next-step suggestions stay).
public enum MediumGuard {
    private static let talkOnlyPhrases = ["should i ", "do you think", "your opinion", "what do you think", "would you recommend",
                                          "any advice", "give me advice", "tell me a joke", "what would you do"]

    public static func isTalkOnly(_ question: String) -> Bool {
        if let requested = PrismRouter.requestedMedium(question) { return requested == .talk }
        let text = " " + SmallTalk.normalise(question) + " "
        if [" draw ", " illustrate ", " render ", " show me "].contains(where: text.contains) { return false }
        return talkOnlyPhrases.contains { text.contains(" " + $0.trimmingCharacters(in: .whitespaces) + " ") }
    }

    /// The event with its drawing removed, or nil when nothing is left of it.
    public static func filter(_ event: BeatStreamEvent) -> BeatStreamEvent? {
        switch event {
        case .sayReady: return event
        case .markReady(_, _, let mark): return mark.kind == NextSteps.kind ? event : nil
        case .beatDone(let id, let beat):
            return .beatDone(beatID: id, beat: Beat(say: beat.say, marks: beat.marks.filter { $0.kind == NextSteps.kind }))
        }
    }
}

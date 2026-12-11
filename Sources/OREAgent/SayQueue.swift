import Foundation
import OREScene

/// Hands each finished sentence to the voice the moment the parser reports it, in beat order, before that beat's marks
/// have streamed. Marks and completed beats are passed on separately for drawing. Records when each event arrived so the
/// delay between the model's first output, the sentence being ready and the first mark can be measured.
public final class SayQueue {
    public struct Timing: Equatable {
        public var sayReadyAt: Double?
        public var firstMarkAt: Double?
        public var beatDoneAt: Double?
    }

    public var onSay: ((_ beatID: Int, _ say: String) -> Void)?
    public var onMark: ((_ beatID: Int, _ index: Int, _ mark: Mark) -> Void)?
    public var onBeat: ((_ beatID: Int, _ beat: Beat) -> Void)?
    public private(set) var timings: [Int: Timing] = [:]
    public private(set) var firstEventAt: Double?
    public private(set) var firstDeltaAt: Double?
    private var nextSay = 0
    private var held: [Int: String] = [:]
    private var silent: Set<Int> = []
    /// Voice and picture together: a sentence is held until its beat's first mark is ready (a card that hosts a 3D stage waits for
    /// the stage), or until the beat ends when it has no marks. Off by default; the app turns it on.
    public var syncSpeechWithMarks = false
    private var waiting: Set<Int> = []
    /// Talk-only sentences before the first drawing wait for it (or for the end of the answer), so the voice never runs ahead of
    /// a drawing that is still being planned.
    private var leading: Set<Int> = []
    private var sawMarks = false

    public init() {}

    public func noteDelta(at now: Double) {
        if firstDeltaAt == nil { firstDeltaAt = now }
    }

    public func ingest(_ events: [BeatStreamEvent], at now: Double) {
        for event in events {
            if firstEventAt == nil { firstEventAt = now }
            switch event {
            case let .sayReady(id, say):
                guard id >= nextSay else { continue }
                timings[id, default: Timing()].sayReadyAt = now
                held[id] = say
                if syncSpeechWithMarks { waiting.insert(id); if !sawMarks { leading.insert(id) } }
                deliverSay()
            case let .markReady(id, index, mark):
                if timings[id]?.firstMarkAt == nil { timings[id, default: Timing()].firstMarkAt = now }
                onMark?(id, index, mark)
                if !sawMarks, mark.kind != NextSteps.kind { sawMarks = true; waiting.subtract(leading.subtracting([id])); leading.removeAll() }
                if waiting.contains(id), index >= 1 || mark.kind != "card" { waiting.remove(id); deliverSay() }
            case let .beatDone(id, beat):
                timings[id, default: Timing()].beatDoneAt = now
                if !(leading.contains(id) && !sawMarks), waiting.remove(id) != nil { deliverSay() }
                if beat.say.isEmpty {
                    silent.insert(id)
                    deliverSay()
                }
                onBeat?(id, beat)
            }
        }
    }

    /// The answer has ended: anything still held (a talk-only reply) is spoken now.
    public func flush() {
        waiting.removeAll(); leading.removeAll()
        deliverSay()
    }

    private func deliverSay() {
        while true {
            let id = nextSay
            if !waiting.contains(id), let text = held.removeValue(forKey: id) {
                nextSay += 1
                onSay?(id, text)
            } else if silent.contains(id) {
                nextSay += 1
            } else {
                return
            }
        }
    }

    /// True when every beat that has marks had its sentence handed to the voice before its first mark arrived.
    public var speechNeverWaitedOnMarks: Bool {
        timings.allSatisfy { id, t in
            if silent.contains(id) { return true }
            guard let say = t.sayReadyAt else { return t.firstMarkAt == nil }
            return t.firstMarkAt.map { say <= $0 } ?? true
        }
    }
}

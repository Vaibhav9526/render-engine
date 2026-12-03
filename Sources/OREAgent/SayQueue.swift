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
                deliverSay()
            case let .markReady(id, index, mark):
                if timings[id]?.firstMarkAt == nil { timings[id, default: Timing()].firstMarkAt = now }
                onMark?(id, index, mark)
            case let .beatDone(id, beat):
                timings[id, default: Timing()].beatDoneAt = now
                if beat.say.isEmpty {
                    silent.insert(id)
                    deliverSay()
                }
                onBeat?(id, beat)
            }
        }
    }

    private func deliverSay() {
        while true {
            let id = nextSay
            if let text = held.removeValue(forKey: id) {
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

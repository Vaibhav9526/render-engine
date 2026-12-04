import CoreGraphics
import Foundation
import OREScene

public enum BeatStreamEvent: Equatable {
    case sayReady(beatID: Int, say: String)
    case markReady(beatID: Int, index: Int, mark: Mark)
    /// The final marks include repairs that needed targets arriving later in the beat.
    case beatDone(beatID: Int, beat: Beat)
}

/// A JSON Lines reader whose strings and mark objects are delivered before the rest of the record.
public struct BeatStreamParser {
    private enum Phase {
        case start, sayKey, sayColon, sayValue, comma, marksKey, marksColon, array, firstMark, nextMark
        case object, afterMark, end, done, invalid
    }

    private let validator: SceneValidator
    private var phase = Phase.start
    private var token = Data()
    private var inString = false
    private var escaped = false
    private var depth = 0
    private var lineLength = 0
    private var line = Data()
    private var beatID = 0
    private var say: String?
    private var marks: [Mark] = []
    public private(set) var skippedLines = 0

    public init(canvas: CGSize, displays: [ScreenshotDisplay] = []) {
        validator = SceneValidator(canvas: canvas, displays: displays)
    }

    public mutating func feed(_ chunk: String) -> [BeatStreamEvent] {
        var events: [BeatStreamEvent] = []
        for byte in chunk.utf8 {
            if beatID >= SceneValidator.maxBeats { break }
            if byte == 0x0A {
                endLine(into: &events)
                continue
            }
            lineLength += 1
            if lineLength <= 262_144 { line.append(byte) }
            guard lineLength <= 262_144 else {
                phase = .invalid
                continue
            }
            read(byte, into: &events)
        }
        return events
    }

    public mutating func finish() -> [BeatStreamEvent] {
        var events: [BeatStreamEvent] = []
        endLine(into: &events)
        return events
    }

    private mutating func read(_ byte: UInt8, into events: inout [BeatStreamEvent]) {
        if phase == .invalid { return }
        if inString || phase == .object {
            readToken(byte, into: &events)
            return
        }
        if byte == 0x20 || byte == 0x09 || byte == 0x0D { return }
        switch phase {
        case .start: phase = byte == 0x7B ? .sayKey : .invalid
        case .sayKey, .marksKey, .sayValue:
            guard byte == 0x22 else { phase = .invalid; return }
            token = Data([byte])
            inString = true
        case .sayColon: phase = byte == 0x3A ? .sayValue : .invalid
        case .comma: phase = byte == 0x2C ? .marksKey : .invalid
        case .marksColon: phase = byte == 0x3A ? .array : .invalid
        case .array: phase = byte == 0x5B ? .firstMark : .invalid
        case .firstMark, .nextMark:
            if phase == .firstMark && byte == 0x5D {
                phase = .end
            } else if byte == 0x7B {
                token = Data([byte])
                depth = 1
                phase = .object
            } else {
                phase = .invalid
            }
        case .afterMark:
            if byte == 0x2C { phase = .nextMark }
            else { phase = byte == 0x5D ? .end : .invalid }
        case .end:
            guard byte == 0x7D else { phase = .invalid; return }
            completeBeat(into: &events)
            phase = .done
        case .done: phase = .invalid
        case .object, .invalid: break
        }
    }

    private mutating func readToken(_ byte: UInt8, into events: inout [BeatStreamEvent]) {
        token.append(byte)
        if inString {
            if escaped { escaped = false; return }
            if byte == 0x5C { escaped = true; return }
            if byte == 0x22 {
                inString = false
                if phase != .object { completeString(into: &events) }
            }
            return
        }
        switch byte {
        case 0x22: inString = true
        case 0x7B, 0x5B: depth += 1
        case 0x7D, 0x5D:
            depth -= 1
            if depth == 0 {
                guard byte == 0x7D else { phase = .invalid; return }
                if let mark = validator.decodeMark(token) { append(mark, into: &events) }
                phase = .afterMark
            }
        default: break
        }
    }

    private mutating func completeString(into events: inout [BeatStreamEvent]) {
        guard let string = try? JSONDecoder().decode(String.self, from: token) else { phase = .invalid; return }
        switch phase {
        case .sayKey: phase = string == "say" ? .sayColon : .invalid
        case .marksKey: phase = string == "marks" ? .marksColon : .invalid
        case .sayValue:
            phase = beginBeat(with: string, into: &events) ? .comma : .invalid
        default: phase = .invalid
        }
    }

    private mutating func beginBeat(with text: String, into events: inout [BeatStreamEvent]) -> Bool {
        let narration = validator.narration(text)
        guard !narration.say.isEmpty || !narration.cues.isEmpty || text.contains("[POINT:none]") else { return false }
        say = narration.say
        if !narration.say.isEmpty { events.append(.sayReady(beatID: beatID, say: narration.say)) }
        for cue in narration.cues { append(cue, into: &events) }
        return true
    }

    private mutating func append(_ mark: Mark, into events: inout [BeatStreamEvent]) {
        if mark.kind == "suggest", marks.filter({ $0.kind == "suggest" }).count >= SceneValidator.maxSuggestions { return }
        let index = marks.count
        marks.append(mark)
        events.append(.markReady(beatID: beatID, index: index, mark: mark))
    }

    private mutating func completeBeat(into events: inout [BeatStreamEvent]) {
        guard let say else { return }
        events.append(.beatDone(beatID: beatID, beat: Beat(say: say, marks: SceneValidator.repairArrows(marks))))
        beatID += 1
        self.say = nil
        marks.removeAll(keepingCapacity: true)
    }

    /// A line that did not follow the say-first order (extra leading keys, marks before say) and so emitted nothing while
    /// streaming. Parse the whole line as ordinary JSON so the beat is late rather than lost.
    private mutating func recoverWholeLine(into events: inout [BeatStreamEvent]) -> Bool {
        guard say == nil, lineLength <= 262_144,
              let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let text = obj["say"] as? String else { return false }
        marks.removeAll(keepingCapacity: true)
        guard beginBeat(with: text, into: &events) else { return false }
        for raw in (obj["marks"] as? [Any]) ?? [] {
            guard JSONSerialization.isValidJSONObject(raw), let data = try? JSONSerialization.data(withJSONObject: raw),
                  let mark = validator.decodeMark(data) else { continue }
            append(mark, into: &events)
        }
        completeBeat(into: &events)
        return true
    }

    private mutating func endLine(into events: inout [BeatStreamEvent]) {
        if phase == .invalid, recoverWholeLine(into: &events) {
            phase = .start
        } else if phase != .start && phase != .done {
            skippedLines += 1
            // Once narration has been sent to voice it cannot be retracted. Close that beat with its accepted marks.
            completeBeat(into: &events)
        }
        phase = .start
        token.removeAll(keepingCapacity: true)
        inString = false
        escaped = false
        depth = 0
        lineLength = 0
        line.removeAll(keepingCapacity: true)
    }
}

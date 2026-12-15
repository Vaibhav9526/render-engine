import Foundation
import OREScene

/// One thing the repair pass changed.
public struct RepairNote: Equatable {
    public var beat: Int
    public var kind: String      // "renamed" | "dropped-unresolved" | "dropped-empty" | "dropped-duplicate"
    public var detail: String
}

/// A deterministic repair pass that runs on the parsed beats before they are drawn. It fixes REFERENCES only: a label whose part
/// name is a near miss ("balance_wheel" for "balanceWheel", "escapment" for "escapement") gets the real name; a label that points
/// at nothing, has no text, or repeats an earlier label is dropped. It never changes a part, a size, a position or a proportion, so
/// it cannot make a wrong model look right (the evaluation metrics still see the model's geometry exactly as written).
public enum AgentRepair {
    public static func repair(_ beats: [Beat], strictness: RepairStrictness = .lenient) -> (beats: [Beat], notes: [RepairNote]) {
        guard strictness != .off, let stageBeat = beats.firstIndex(where: { $0.marks.contains { $0.kind == "stage3d" } }),
              let stage = StageMergeRepair.apply(beats)[stageBeat].marks.first(where: { $0.kind == "stage3d" }) else { return (beats, []) }
        let keys = StageBuilder.resolved(from: stage).keys
        guard !keys.isEmpty else { return (beats, []) }
        var out = beats
        var notes: [RepairNote] = []
        var seen = Set<String>()
        for b in out.indices {
            var kept: [Mark] = []
            for var mark in out[b].marks {
                guard mark.kind == "label3d", mark.stageID == nil || stage.stageID == nil || mark.stageID == stage.stageID else {
                    kept.append(mark); continue
                }
                if (mark.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    notes.append(RepairNote(beat: b, kind: "dropped-empty", detail: mark.partName ?? mark.partID.map(String.init) ?? "?"))
                    continue
                }
                var position: Int?
                if let name = mark.partName, !name.isEmpty {
                    position = resolve(name, keys: keys, strictness: strictness)
                    if let position, keys[position] != name.lowercased() {
                        notes.append(RepairNote(beat: b, kind: "renamed", detail: "\(name) -> \(keys[position])"))
                        mark.partName = keys[position]
                    }
                } else if let id = mark.partID, (1...keys.count).contains(id) {
                    position = id - 1
                }
                guard let position else {
                    notes.append(RepairNote(beat: b, kind: "dropped-unresolved", detail: mark.partName ?? mark.partID.map(String.init) ?? "?"))
                    continue
                }
                let signature = "\(position)|\((mark.text ?? "").lowercased())"
                if !seen.insert(signature).inserted {
                    notes.append(RepairNote(beat: b, kind: "dropped-duplicate", detail: keys[position]))
                    continue
                }
                kept.append(mark)
            }
            out[b].marks = kept
        }
        return (out, notes)
    }

    /// Index of the part a name means, or nil. Exact, prefix and substring first (the same order `StageBuilder` uses), then the same
    /// on names stripped of case, spaces, underscores and hyphens, then the nearest spelling within the strictness's edit distance.
    public static func resolve(_ name: String, keys: [String], strictness: RepairStrictness) -> Int? {
        let key = name.lowercased()
        if let i = keys.firstIndex(of: key) ?? keys.firstIndex(where: { $0.hasPrefix(key) }) ?? keys.firstIndex(where: { $0.contains(key) }) { return i }
        let flat = Self.flat(key)
        guard flat.count >= 3 else { return nil }
        let flatKeys = keys.map(Self.flat)
        if let i = flatKeys.firstIndex(of: flat) ?? flatKeys.firstIndex(where: { $0.hasPrefix(flat) }) ?? flatKeys.firstIndex(where: { $0.contains(flat) }) { return i }
        guard flat.count >= 5 else { return nil }
        let limit = strictness == .strict ? 1 : 2
        var best: (Int, Int)?
        var tie = false
        for (i, k) in flatKeys.enumerated() {
            let d = editDistance(flat, k)
            guard d <= limit else { continue }
            if let b = best { if d < b.1 { best = (i, d); tie = false } else if d == b.1, keys[i] != keys[b.0] { tie = true } } else { best = (i, d) }
        }
        // Lenient also tries "wheel balance" against "balance wheel": the same words in another order.
        if best == nil || tie, strictness == .lenient {
            let words = Set(key.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            if words.count >= 2 {
                let matches = keys.indices.filter { Set(keys[$0].split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)) == words }
                if matches.count == 1 { return matches[0] }
            }
        }
        return tie ? nil : best?.0
    }

    static func flat(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var row = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = row
        }
        return previous[y.count]
    }
}

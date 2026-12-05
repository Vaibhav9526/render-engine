import Foundation

/// Makes sure every 3D label points at a part that is really in the final stage, and says what it names.
///
/// The model writes `{"do":"label3d","partID":"valve","text":"Exhaust valve"}`. Models misspell, pluralise, number parts
/// they named, name parts that a later edit removed, or label a part with the wrong word. Each label is resolved to the 1-based
/// part number the renderer uses, by (in order): the part's number or id, its exact name, its singular/plural form, a name that
/// contains or is contained in the word, and finally a near-miss spelling. When the word fits several parts the label's own
/// text decides. A label whose part cannot be found is dropped and the reason is logged: it must never be drawn pointing at nothing.
public enum LabelResolver {
    public struct Identity {
        /// The key the stage builder gave the part (lowercased name, id or position).
        public var key: String
        /// The model's own spelling of the name, if it gave one.
        public var name: String?
        public var id: Int?
        public init(key: String, name: String?, id: Int?) { self.key = key; self.name = name; self.id = id }
        var isNamed: Bool { name != nil }
    }

    public enum Outcome: Equatable {
        case part(index: Int, how: String)
        case drop(reason: String)
    }

    /// A near-miss spelling is accepted at or above this similarity (1 is identical).
    public static let fuzzyThreshold = 0.72

    // MARK: Words

    static func compact(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// Without a trailing counter ("proton_1" is a proton) and in the singular.
    static func stem(_ text: String) -> String {
        var word = compact(text)
        while let last = word.last, last.isNumber, word.count > 3 { word.removeLast() }
        if word.hasSuffix("ies"), word.count > 4 { return String(word.dropLast(3)) + "y" }
        for suffix in ["ches", "shes", "sses", "xes"] where word.hasSuffix(suffix) { return String(word.dropLast(2)) }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 3 { return String(word.dropLast()) }
        return word
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { stem(String($0)) }.filter { $0.count >= 2 }
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var row = [i] + [Int](repeating: 0, count: y.count)
            for j in 1...y.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = row
        }
        return 1 - Double(previous[y.count]) / Double(max(x.count, y.count))
    }

    /// How well one word names a part: 1 exact, 0.95 same singular, then containment and near-miss spelling. Below 0.6 is no match.
    static func score(word: String, key: String) -> Double {
        let w = compact(word), k = compact(key)
        guard !w.isEmpty, !k.isEmpty else { return 0 }
        if w == k { return 1 }
        let ws = stem(word), ks = stem(key)
        if ws == ks { return 0.95 }
        let (short, long) = ws.count <= ks.count ? (ws, ks) : (ks, ws)
        if short.count >= 3, long.contains(short) { return 0.7 }   // equal for every part that contains the word, so the label's text can choose
        let sim = similarity(ws, ks)
        return sim >= fuzzyThreshold ? 0.5 + 0.1 * sim : 0
    }

    /// Does the label's own text talk about this part? ("Connecting rod" is about "rod"; it is not about "piston".)
    /// 2: the text contains the whole part name ("Exhaust valve" for exhaust_valve); 1: one of its words is part of the name
    /// ("valve" in intake_valve); 0: not about it.
    static func relatedness(text: String, to identity: Identity) -> Int {
        guard let name = identity.name ?? (Int(identity.key) == nil ? identity.key : nil) else { return 0 }
        let base = stem(name)
        guard base.count >= 3 else { return 0 }
        if compact(text).contains(base) { return 2 }
        return words(text).contains { $0.count >= 4 && (base.contains($0) || $0 == base) } ? 1 : 0
    }

    static func related(text: String, to identity: Identity) -> Bool { relatedness(text: text, to: identity) > 0 }

    // MARK: Resolution

    public static func resolve(ref: String?, number: Int?, text: String?, identities: [Identity]) -> Outcome {
        guard !identities.isEmpty else { return .drop(reason: "the stage has no parts") }
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var chosen: (index: Int, how: String)?

        if let number {
            if let at = identities.firstIndex(where: { $0.id == number }) { chosen = (at, "id") }
            else if let at = identities.firstIndex(where: { $0.key == String(number) }) { chosen = (at, "key") }
            else if (1...identities.count).contains(number) { chosen = (number - 1, "position") }
            else { return .drop(reason: "part \(number) is not in the stage (it has \(identities.count) parts)") }
        } else if let ref, !ref.isEmpty {
            let scored = identities.enumerated().map { index, identity in
                (index: index, score: max(score(word: ref, key: identity.key), identity.name.map { score(word: ref, key: $0) } ?? 0))
            }
            let best = scored.map(\.score).max() ?? 0
            if best >= 0.6 {
                let top = scored.filter { $0.score >= best - 0.0001 }
                if top.count > 1, !text.isEmpty,
                   let related = top.max(by: { relatedness(text: text, to: identities[$0.index]) < relatedness(text: text, to: identities[$1.index]) }),
                   relatedness(text: text, to: identities[related.index]) > 0 {
                    chosen = (related.index, "name, then the label text")
                } else {
                    chosen = (top[0].index, top.count > 1 ? "first of \(top.count) parts with that name" : (best >= 0.95 ? "name" : "close name"))
                }
            }
        }
        if chosen == nil, !text.isEmpty {
            // No usable reference: the text itself may name exactly one part.
            let hits = identities.indices.filter { related(text: text, to: identities[$0]) }
            if hits.count == 1 { chosen = (hits[0], "label text") }
        }
        guard var found = chosen else {
            return .drop(reason: "no part in the stage is called '\(ref ?? number.map(String.init) ?? text)'")
        }
        // The label says one thing and points at another: follow the words when they name exactly one other part.
        // A reference that matched a name exactly is trusted unless the text is exactly another part's name.
        let exactRef = found.how == "name" || found.how == "id"
        if !text.isEmpty, !related(text: text, to: identities[found.index]) {
            let others = identities.indices.filter { $0 != found.index && relatedness(text: text, to: identities[$0]) == 2 }
            let exactText = others.filter { stem(text) == stem(identities[$0].name ?? identities[$0].key) }
            if others.count == 1, !exactRef || !exactText.isEmpty { found = (others[0], "label text names another part than '\(ref ?? "")'") }
        }
        return .part(index: found.index, how: found.how)
    }

    // MARK: Whole scene

    /// "sparkPlug" and "spark_plug" read as "Spark plug".
    public static func humanize(_ name: String) -> String {
        var out = ""
        for ch in name {
            if ch == "_" || ch == "-" { out.append(" ") }
            else if ch.isUppercase, let last = out.last, last.isLowercase { out.append(" "); out.append(contentsOf: ch.lowercased()) }
            else { out.append(contentsOf: out.isEmpty ? ch.uppercased() : String(ch).lowercased()) }
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces)
        let withoutCounter = trimmed.replacingOccurrences(of: #" ?\d+$"#, with: "", options: .regularExpression)
        return withoutCounter.isEmpty ? trimmed : withoutCounter
    }

    /// Parts the narration commonly names without wanting a label ("the base of it").
    private static let generic: Set<String> = ["base", "body", "part", "side", "top", "bottom", "ground", "plate", "wall"]
    public static let maxAddedLabelsPerBeat = 3

    /// Returns the beats with every label3d pointing at a real part (1-based `partID`, `partName` cleared), or removed.
    /// - Parameters:
    ///   - stageID: the stage mark's id; a label for another stage id is dropped.
    ///   - hasStage: false when the stage is not (yet) known: every label is then held back.
    ///   - addNamedFromNarration: also label parts the beat's sentence names that no label covers (otherwise only logged).
    public static func repair(beats: [Beat], identities: [Identity], stageID: String?, hasStage: Bool,
                              addNamedFromNarration: Bool = false) -> [Beat] {
        var beats = beats
        var labelled = Set<Int>()
        var seenPairs = Set<String>()
        for b in beats.indices {
            beats[b].marks = beats[b].marks.compactMap { mark in
                guard mark.kind == "label3d" else { return mark }
                guard hasStage else {
                    ORELog.note("label '\(mark.text ?? "")' held back: its stage has not arrived")
                    return nil
                }
                if let id = mark.stageID, let stageID, id != stageID {
                    ORELog.note("dropped label '\(mark.text ?? "")': it names stage '\(id)' but the stage is '\(stageID)'")
                    return nil
                }
                let ref = mark.partName
                let outcome = resolve(ref: ref, number: mark.partID, text: mark.text, identities: identities)
                switch outcome {
                case .drop(let reason):
                    ORELog.note("dropped label '\(mark.text ?? "")': \(reason)")
                    return nil
                case .part(let index, let how):
                    var fixed = mark
                    fixed.partID = index + 1
                    fixed.partName = nil
                    let identity = identities[index]
                    var text = (fixed.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty {
                        guard let name = identity.name else {
                            ORELog.note("dropped label for part \(index + 1): it has no text and the part has no name")
                            return nil
                        }
                        text = humanize(name)
                        ORELog.note("label for '\(name)' had no text: wrote '\(text)'")
                    }
                    fixed.text = text
                    let pair = "\(index)|\(compact(text))"
                    guard seenPairs.insert(pair).inserted else {
                        ORELog.note("dropped duplicate label '\(text)' for part \(index + 1)")
                        return nil
                    }
                    if how.contains("label text") || how.hasPrefix("first of") || how == "close name" || how == "position" {
                        ORELog.note("label '\(text)' resolved to part \(index + 1) (\(how))")
                    }
                    labelled.insert(index)
                    return fixed
                }
            }
        }
        // The narration names parts the beat's labels do not cover: label them, so the voice and the sheet agree.
        guard hasStage else { return beats }
        for b in beats.indices {
            guard let first = beats[b].marks.first(where: { $0.kind == "label3d" }) else { continue }
            let spoken = Set(words(beats[b].say))
            let spokenCompact = compact(beats[b].say)
            var added = 0
            for (index, identity) in identities.enumerated() where !labelled.contains(index) && added < maxAddedLabelsPerBeat {
                guard let name = identity.name else { continue }
                let base = stem(name)
                guard base.count >= 4, !generic.contains(base) else { continue }
                guard spoken.contains(base) || (base.count >= 6 && spokenCompact.contains(base)) else { continue }
                guard addNamedFromNarration else {
                    ORELog.note("narration names '\(name)' but no label points at it")
                    labelled.insert(index)
                    continue
                }
                var label = Mark(kind: "label3d", text: humanize(name), duration: 0.3, advance: 0.21)
                label.stageID = first.stageID
                label.partID = index + 1
                beats[b].marks.append(label)
                labelled.insert(index)
                added += 1
                ORELog.note("narration names '\(name)' but no label did: added '\(label.text ?? "")'")
            }
        }
        return beats
    }
}

/// Repairs for beats that would put a card or a 3D model on screen with nothing said and nothing in it.
public enum SceneRepair {
    /// A 3D stage (and the card around it) in a beat with no narration waits for the next beat that has some: nobody should see a
    /// model appear in silence. With no such beat they are removed.
    public static func holdSilentStages(_ beats: [Beat]) -> [Beat] {
        var beats = beats
        for i in beats.indices where beats[i].say.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard beats[i].marks.contains(where: { $0.kind == "stage3d" }) else { continue }
            let held = beats[i].marks.filter { $0.kind == "stage3d" || $0.kind == "card" }
            beats[i].marks.removeAll { $0.kind == "stage3d" || $0.kind == "card" }
            if let next = beats.indices.first(where: { $0 > i && !beats[$0].say.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                beats[next].marks.insert(contentsOf: held, at: 0)
                ORELog.note("a 3D model had no narration in beat \(i): held until beat \(next)")
            } else {
                ORELog.note("a 3D model had no narration in beat \(i) and none followed: not drawn")
            }
        }
        return beats
    }

    /// Does anything else in the answer sit on this card?
    private static func hasContent(_ card: Mark, in beats: [Beat], stageRect: CGRect?) -> Bool {
        guard let rect = card.rect else { return true }
        if let stageRect, rect.intersects(stageRect) { return true }
        for beat in beats {
            for m in beat.marks where m.kind != "card" && m.kind != "suggest" {
                if let id = card.cardID, m.cardID == id { return true }
                if let at = m.at, rect.contains(at) { return true }
                if let points = m.points, points.contains(where: rect.contains) { return true }
                if let r = m.rect, r.intersects(rect) { return true }
            }
        }
        return false
    }

    /// Removes window cards (and untitled cards) that have nothing on them and no 3D stage in them, for example because the
    /// model's stream was cut off before the content arrived: a bare frame is a blank render. A titled plain card is a heading and stays.
    public static func dropEmptyCards(_ beats: [Beat], stageRect: CGRect?) -> [Beat] {
        let original = beats
        var beats = beats
        for b in beats.indices {
            beats[b].marks.removeAll { m in
                guard m.kind == "card", m.style == "window" || (m.text ?? "").isEmpty,
                      !hasContent(m, in: original, stageRect: stageRect) else { return false }
                ORELog.note("dropped an empty card '\(m.text ?? "")' (nothing is drawn on it)")
                return true
            }
        }
        return beats
    }
}

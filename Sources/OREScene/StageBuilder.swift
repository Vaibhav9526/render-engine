import CoreGraphics
import Foundation
import simd

/// Turns the model's `stage3d` mark into a renderable `StageScene` and sizes the sheet it sits on from the model's real
/// extents, so tall, wide and tiny models are never squeezed into a rectangle that clips them.
public enum StageBuilder {
    /// Live app: the model floats straight on the screen with no window card and no white sheet, like the product.
    nonisolated(unsafe) public static var frameless = false
    /// Mean brightness (0 black ... 1 white) of the screen behind the model; decides whether a backing is needed (see ModelTone).
    nonisolated(unsafe) public static var backdropLuminance: Double?
    /// The screenshot as busy/brightness tiles, when the live app has one: decides the backing from what is under the model.
    nonisolated(unsafe) public static var backdropTiles: BackdropTiles?
    /// Live app: at most this many labels per answer (the product names the 3 or 4 parts that matter, not every part). Nil: no cap.
    nonisolated(unsafe) public static var maxLabels: Int?
    /// Horizontal centre of a frameless model as a fraction of the screen; the product moves it right when a photo card sits beside it.
    nonisolated(unsafe) public static var centerX: CGFloat = 0.5
    /// Live app only: an authored "orbit":0 holds a model still only when it has a cutaway; solid objects keep their turntable.
    nonisolated(unsafe) public static var holdOnlyCutaways = false

    public static let minimumSheet = CGSize(width: 420, height: 320)
    public static let maximumFraction: CGFloat = 0.7
    public static let margin: CGFloat = 16

    private static func vector(_ values: [Double]?) -> SIMD3<Float>? {
        guard let v = values, v.count >= 3, v.prefix(3).allSatisfy({ $0.isFinite }) else { return nil }
        return SIMD3(Float(v[0]), Float(v[1]), Float(v[2]))
    }

    /// The agent's parts (kind, pos, scale, rot, mat, color) as renderer parts. Unknown kinds and materials are the
    /// renderer's to fall back on; nothing here throws.
    public static func parts(from mark: Mark) -> [StagePart] { resolved(from: mark).parts }

    /// The renderer's parts plus, parallel to them, the key the model used to refer to each (its name, its number, or its
    /// position). The renderer numbers parts 1...N in this order, which is what a label's `partID` must be.
    public static func resolved(from mark: Mark) -> (parts: [StagePart], keys: [String]) {
        let full = resolvedFull(from: mark)
        return (full.parts, full.keys)
    }

    /// "cut" opens revolved shells only; on a box it did nothing, so a dissect answer's box casing (microwave, padlock) stayed shut and
    /// hid every part inside. An unrotated box with "cut" becomes an open box: back, sides, top and bottom walls, no front (+z, the
    /// side the cutaway camera faces). The back wall keeps the name, so labels and parents still find it.
    static func openCutBoxes(_ parts: [StagePartMotion]) -> [StagePartMotion] {
        parts.flatMap { part -> [StagePartMotion] in
            guard part.kind.lowercased() == "box", (part.shape?.cut ?? 0) > 0, let size = part.shape?.size, size.count == 3,
                  size.allSatisfy({ $0 > 0 && $0.isFinite }), (part.rot ?? []).allSatisfy({ $0 == 0 }), part.shape?.around == nil else { return [part] }
            let (w, h, d) = (size[0], size[1], size[2])
            let t = max(min(w, h, d) * 0.05, 0.01)
            let c = part.pos ?? [0, 0, 0]
            guard c.count == 3 else { return [part] }
            func wall(_ suffix: String, _ offset: [Double], _ dims: [Float]) -> StagePartMotion {
                var p = part
                p.name = suffix.isEmpty ? part.name : (part.name ?? "box") + suffix
                p.pos = [c[0] + offset[0], c[1] + offset[1], c[2] + offset[2]]
                p.shape?.size = dims
                p.shape?.cut = nil
                p.shape?.cutAt = nil
                if !suffix.isEmpty { p.loop = nil; p.pose = nil; p.sfx = "none" }
                return p
            }
            let (hw, hh, hd, ht) = (Double(w) / 2, Double(h) / 2, Double(d) / 2, Double(t) / 2)
            return [wall("", [0, 0, -hd + ht], [w, h, t]),
                    wall("Left", [-hw + ht, 0, 0], [t, h, d]), wall("Right", [hw - ht, 0, 0], [t, h, d]),
                    wall("Top", [0, hh - ht, 0], [w, t, d]), wall("Bottom", [0, -hh + ht, 0], [w, t, d])]
        }
    }

    /// Parts with "mirror" also get their mirror image across the model's centre plane (x = 0 for "x", z = 0 for "z"), placed right
    /// after the original so later attach and parent references still point backwards. A reflection is exact without new geometry:
    /// the position and path flip on that axis, the two other rotation angles change sign, and the mesh is flipped in its own frame
    /// (a -1 stretch; a legacy part flips its scale). Attach faces and partners follow: "seat:left" becomes "seat:right", and a
    /// partner that was itself mirrored is swapped for its copy.
    public static func mirrored(_ parts: [StagePartMotion]) -> [StagePartMotion] {
        var out: [StagePartMotion] = []
        var copyName: [String: String] = [:]   // original name -> its mirror's name, per axis
        for part in parts {
            var family = [part]
            for axis in (part.mirror ?? []).compactMap({ ["x": 0, "z": 2][$0.lowercased()] }) where family.count < 4 {
                family += family.map { reflect($0, axis: axis, copyName: &copyName) }
            }
            out += family
        }
        return out
    }

    private static func reflect(_ part: StagePartMotion, axis: Int, copyName: inout [String: String]) -> StagePartMotion {
        var m = part
        m.mirror = nil
        let side = axis == 0 ? "x" : "z"
        if let name = part.name {
            let copy = name + " (mirror \(side))"
            copyName[side + ":" + name] = copy
            m.name = copy
        }
        m.id = nil
        if var p = m.pos, p.count == 3 { p[axis] = -p[axis]; m.pos = p }
        if var r = m.rot, r.count == 3 { for i in 0..<3 where i != axis { r[i] = -r[i] }; m.rot = r }
        if var loops = m.loop {
            for i in loops.indices { loops[i].path = loops[i].path?.map { var q = $0; if q.count == 3 { q[axis] = -q[axis] }; return q } }
            m.loop = loops
        }
        if let attach = m.attach {
            let fields = attach.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            if fields.count == 2 {
                let swap = axis == 0 ? ["left": "right", "right": "left"] : ["front": "back", "back": "front"]
                let target = copyName[side + ":" + fields[0]] ?? fields[0]
                m.attach = target + ":" + (swap[fields[1].lowercased()] ?? fields[1])
            }
        }
        if let parent = m.parentName { m.parentName = copyName[side + ":" + parent] ?? parent }
        if let driver = m.meshWith { m.meshWith = copyName[side + ":" + driver] ?? driver }
        if let driver = m.beltFrom { m.beltFrom = copyName[side + ":" + driver] ?? driver }
        // A named endpoint reflects exactly: its face and offset flip, and a partner with its own mirror copy is swapped for it.
        func reflectRef(_ ref: PartPointRef?) -> PartPointRef? {
            guard var ref else { return nil }
            let fields = ref.name.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            let swap = axis == 0 ? ["left": "right", "right": "left"] : ["front": "back", "back": "front"]
            let target = copyName[side + ":" + fields[0]] ?? fields[0]
            ref.name = fields.count == 2 ? target + ":" + (swap[fields[1].lowercased()] ?? fields[1]) : target
            if ref.offset.count == 3 { ref.offset[axis] = -ref.offset[axis] }
            return ref
        }
        let named = m.fromRef != nil || m.toRef != nil
        m.fromRef = reflectRef(m.fromRef)
        m.toRef = reflectRef(m.toRef)
        if named { return m }   // placed by its endpoints, which already reflected; a round section needs nothing more
        if var shape = m.shape, !shape.isEmpty {
            if var from = shape.from, from.count == 3, var to = shape.to, to.count == 3 {
                // A part between two points is placed by them: mirror the points, its round section needs nothing more.
                from[axis] = -from[axis]; to[axis] = -to[axis]
                shape.from = from; shape.to = to
            } else {
                var stretch = shape.stretch ?? [1, 1, 1]
                if stretch.count == 3 { stretch[axis] = -stretch[axis] }
                shape.stretch = stretch
            }
            m.shape = shape
        } else {
            var scale = m.scale ?? [1, 1, 1]
            if scale.count == 3 { scale[axis] = -scale[axis] }
            m.scale = scale
        }
        return m
    }

    /// `resolved`, plus how the model named each part (its own spelling and number) for label matching.
    public static func resolvedFull(from mark: Mark) -> (parts: [StagePart], keys: [String], identities: [LabelResolver.Identity]) {
        var own = openCutBoxes(mirrored(Array((mark.parts ?? []).prefix(40))))
        StageSolver.repairStrutOrigins(&own)
        // Models often write rotations in radians (1.57) although degrees are asked for. Whole-degree values are far
        // more likely to be integers, so a small, fractional set of angles is read as radians.
        let angles = own.flatMap { $0.rot ?? [] }.filter { $0.isFinite }
        let radians = !angles.isEmpty && angles.allSatisfy({ abs($0) <= 6.4 }) && angles.contains { abs($0 - $0.rounded()) >= 0.05 }
        var motions: [(part: StagePartMotion, own: Bool)] = own.map { ($0, true) }
        // Nothing animated by the model: give working parts their natural motion (MotionInference).
        for (index, loops) in MotionInference.loops(for: motions.map(\.part)) { motions[index].part.loop = loops }
        var parts: [StagePart] = []
        var keys: [String] = []
        var identities: [LabelResolver.Identity] = []
        for (index, entry) in motions.enumerated() {
            let p = entry.part
            var rot = vector(p.rot)
            if radians, entry.own, let r = rot { rot = r * (180 / .pi) }
            let parent = (p.parent.flatMap { keys.firstIndex(of: String($0)) } ?? p.parentName.flatMap { keys.firstIndex(of: $0.lowercased()) }).map { $0 + 1 }
            // A glowing ring is a torus that glows unless the model chose another material.
            let mat = p.mat ?? (p.kind.lowercased() == "glowring" ? "glow" : nil)
            var part = StagePart(kind: p.kind, pos: vector(p.pos), scale: vector(p.scale), rot: rot,
                                 mat: mat, color: p.color, pose: p.pose, parent: parent, shape: p.shape)
            part.name = p.name
            part.step = p.step
            part.sfx = SfxCue.canonical(p.sfx)
            let loops = usableLoops(p)
            // The animator applies displacement from the first waypoint. Bare paths are in stage coordinates.
            if part.pos == nil { part.pos = vector(loops.first { $0.type == "flow" }?.path?.first) }
            let key = (p.name ?? p.id.map(String.init) ?? String(index + 1)).lowercased()
            // Flow and ripple loops can ask for several copies spread over the cycle (drops, rings); each copy is a part of its own.
            let copies = loops.compactMap { $0.type == "flow" || $0.type == "ripple" ? $0.count : nil }.first ?? 1
            for copy in 0..<min(max(copies, 1), 6) {
                part.loops = loops.map { loop in
                    var l = loop
                    l.count = nil
                    if copies > 1, loop.type == "flow" || loop.type == "ripple" {
                        l.phase = ((loop.phase ?? 0) + Double(copy) / Double(copies)).truncatingRemainder(dividingBy: 1)
                    }
                    return l
                }
                if part.loops?.isEmpty == true { part.loops = nil }
                // Endpoints named after earlier parts become exact points, so a rod or strut meets its joints.
                if p.fromRef != nil || p.toRef != nil {
                    var shape = part.shape ?? StageShape()
                    let a = p.fromRef.flatMap { StageSolver.point($0, keys: keys, parts: parts) }
                    let b = p.toRef.flatMap { StageSolver.point($0, keys: keys, parts: parts) }
                    if let a { shape.from = [a.x, a.y, a.z] }
                    if let b { shape.to = [b.x, b.y, b.z] }
                    if shape.from != nil && shape.to != nil { part.shape = shape; part.pos = nil }
                    // Both ends on parts: the rod follows them while they move (a connecting rod between a piston and a crank).
                    func number(_ ref: PartPointRef?) -> Int? {
                        let base = ref?.name.lowercased().split(separator: ":").first.map { $0.trimmingCharacters(in: .whitespaces) }
                        return base.flatMap { keys.lastIndex(of: $0) }.map { $0 + 1 }
                    }
                    if let a, let b, let from = number(p.fromRef), let to = number(p.toRef) {
                        part.link = StageLink(from: from, to: to, fromPoint: a, toPoint: b)
                    }
                }
                // Driven by an earlier part's teeth or belt: its angle is worked out from the driver's every frame.
                for (name, kind) in [(p.meshWith, "mesh"), (p.beltFrom, "belt")] {
                    if let name, let i = keys.lastIndex(of: name.lowercased().trimmingCharacters(in: .whitespaces)) {
                        part.drive = StageDrive(from: i + 1, kind: kind)
                    }
                }
                if let s = p.slide, s.count == 3 {
                    let v = SIMD3(Float(s[0]), Float(s[1]), Float(s[2]))
                    if simd_length(v) > 1e-6 { part.slide = simd_normalize(v) }
                }
                var repaired = StageRepair.apply(part).part
                if let spec = p.attach, p.shape?.from == nil, p.shape?.to == nil,
                   let position = StageSolver.position(repaired, attachedTo: spec, keys: keys, parts: parts) {
                    repaired.pos = position
                }
                parts.append(repaired)
                let copyKey = copy == 0 ? key : "\(key)#\(copy + 1)"
                keys.append(copyKey)
                // Extra copies of a looping part stay anonymous, so a label cannot be ambiguous between them.
                identities.append(LabelResolver.Identity(key: copyKey, name: copy == 0 ? p.name : nil, id: copy == 0 ? p.id : nil))
            }
        }
        return (parts, keys, identities)
    }

    /// The part's valid loops (at most 4). The older `spin` ([period]) and `bob` (distance) fields become loops too.
    static func usableLoops(_ p: StagePartMotion) -> [StagePartLoop] {
        var loops = (p.loop ?? []).filter { $0.problem == nil }
        if loops.isEmpty {
            if let spin = p.spin?.first, spin.isFinite, spin != 0 {
                loops.append(StagePartLoop(type: "spin", axis: [0, 1, 0], period: min(max(abs(spin), 0.2), 60)))
            }
            if let bob = p.bob, bob.isFinite, bob != 0 {
                loops.append(StagePartLoop(type: "bob", axis: [0, 1, 0], period: 2, amp: min(max(bob, -10), 10)))
            }
        }
        return Array(loops.prefix(StagePartLoop.maxPerPart))
    }

    /// The mark's valid emitters (at most 3), each with the stage time it starts: once the part it names has grown in, else shortly
    /// after the stage appears.
    public static func emitters(from mark: Mark, keys: [String]) -> [StageEmitter] {
        (mark.emitters ?? []).filter { $0.problem == nil }.prefix(StageEmitter.maxPerStage).map { source in
            var e = source
            e.max = min(e.max ?? StageEmitter.maxParticles, StageEmitter.maxParticles)
            if e.start == nil {
                if let after = e.after?.lowercased(), let at = keys.firstIndex(of: after) ?? keys.firstIndex(where: { $0.hasPrefix(after) }) {
                    e.start = StageEmitter.grownAt(index: at) + 0.1
                } else { e.start = 0.6 }
            }
            return e
        }
    }

    /// What the engine-style repairs changed in the model's parts, worded for the model (for example "turned the same way by axis and rot").
    public static func warnings(from mark: Mark) -> [String] {
        (mark.parts ?? []).prefix(40).enumerated().flatMap { index, p -> [String] in
            let part = StagePart(kind: p.kind, pos: vector(p.pos), scale: vector(p.scale), rot: vector(p.rot), shape: p.shape)
            let name = p.name ?? p.id.map(String.init) ?? String(index + 1)
            return StageRepair.apply(part).warnings.map { "part \(name): \($0)" }
        }
    }

    /// Half-sizes of the parts along x (width), y (height) and z (depth), from positions and scales.
    public static func extents(of parts: [StagePart]) -> SIMD3<Float> {
        guard !parts.isEmpty else { return SIMD3(1, 1, 1) }
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for part in parts {
            let center = part.pos ?? .zero
            // A part built from physical parameters reports the bounds of its real mesh (an offset lathe, a ring of blades, a row of
            // copies sit where they are built), not a box around its position.
            if let box = StageRepair.approximateBounds(of: part) {
                if (part.rot ?? .zero) == .zero {
                    lo = simd_min(lo, center + box.low)
                    hi = simd_max(hi, center + box.high)
                } else {
                    // A rotated part can reach as far as its farthest corner in any direction.
                    let reach = simd_max(simd_abs(box.low), simd_abs(box.high))
                    let sphere = SIMD3<Float>(repeating: simd_length(reach))
                    lo = simd_min(lo, center - sphere)
                    hi = simd_max(hi, center + sphere)
                }
                continue
            }
            let scale = part.scale ?? SIMD3(repeating: 1)
            // An unrotated part keeps its shape; a rotated one can reach up to its largest half-size in any direction.
            let rotated = (part.rot ?? .zero) != .zero
            let reach = rotated ? SIMD3<Float>(repeating: max(abs(scale.x), abs(scale.y), abs(scale.z)) * 0.5)
                                : SIMD3<Float>(abs(scale.x), abs(scale.y), abs(scale.z)) * 0.5
            lo = simd_min(lo, center - reach)
            hi = simd_max(hi, center + reach)
        }
        return simd_max(hi - lo, SIMD3(repeating: 0.001))
    }

    /// Frameless: a drawing goes straight onto the screen, with no white page behind it. The card's title stays as plain text where the
    /// card's top-left corner was.
    static func stripCards(_ beats: [Beat]) -> [Beat] {
        var infoCount = 0
        return beats.map { beat in
            var beat = beat
            var marks: [Mark] = []
            for mark in beat.marks {
                guard mark.kind == "card" else { marks.append(mark); continue }
                // A light info card (specs, a wiring key, a short list) is kept: the product shows these as light window cards
                // even on a dark screen. It never hosts the model (see `isInfoCard`).
                if mark.style?.lowercased() == "info" {
                    var info = mark
                    info.style = "window"
                    info.cardID = "info-\(infoCount)"
                    infoCount += 1
                    marks.append(info)
                    continue
                }
                if let title = mark.text, !title.isEmpty, let rect = mark.rect {
                    var text = mark
                    text.kind = "text"
                    text.at = CGPoint(x: rect.minX + 16, y: rect.minY + 14)
                    text.rect = nil
                    text.size = 26
                    marks.append(text)
                }
            }
            beat.marks = marks
            return beat
        }
    }

    /// An info card kept by `stripCards`: never the model's host, never removed with it.
    static func isInfoCard(_ mark: Mark) -> Bool { mark.kind == "card" && (mark.cardID ?? "").hasPrefix("info-") }

    /// Keeps the first `limit` label3d marks of the answer and drops the rest.
    static func capLabels(_ beats: [Beat], to limit: Int) -> [Beat] {
        var kept = 0
        return beats.map { beat in
            var beat = beat
            beat.marks = beat.marks.filter { mark in
                guard mark.kind == "label3d" else { return true }
                kept += 1
                return kept <= limit
            }
            return beat
        }
    }

    /// Extra sheet width for the label columns beside a model.
    public static let labelRoom = 1.3

    /// The sheet: aspect follows the object (a tall object gets a tall sheet), at least 420 x 320 points, at most 70% of
    /// the canvas, centred on the model's requested rectangle (or the right of the screen) and kept on the canvas.
    public static func sheetRect(parts: [StagePart], requested: CGRect?, canvas: CGSize, heightFraction: CGFloat = 0.5, frameless: Bool = false) -> CGRect {
        let size = extents(of: parts)
        // The size seen from the default view (a few tenths of a radian off the front, tilted 15 degrees): the width is mostly x with a
        // little of the depth, the height is y with a little of the length and depth tilted into view. Measured against the
        // renderer's real projection in the self-tests (FramingTests). A wide model gets 30% extra width: its labels stand in columns
        // beside it, not on it.
        let wide = Double(0.92 * size.x + 0.4 * size.z) * labelRoom
        let tall = Double(0.97 * size.y + 0.15 * (size.x + size.z))
        let aspect = min(max(wide / max(tall, 0.001), 0.55), 2.0)
        // Frameless: no card to leave room for, but the product's models stay about a quarter to a third of the screen wide (measured
        // 20 to 35 percent in docs/clicky-standard.md), and on a light screen this sheet is the light card (measured about 53 percent
        // of the width): 60 percent of the width and two thirds of the height keep a wide model, with its label room, inside that.
        let maxW = canvas.width * (frameless ? 0.6 : maximumFraction), maxH = canvas.height * (frameless ? 0.66 : maximumFraction)
        var height = min(max(canvas.height * heightFraction, minimumSheet.height), maxH)
        var width = height * CGFloat(aspect)
        if width > maxW { width = maxW; height = width / CGFloat(aspect) }
        width = max(width, minimumSheet.width)
        height = max(height, minimumSheet.height)
        width = min(width, canvas.width - 2 * margin)
        height = min(height, canvas.height - 2 * margin)
        let center = requested.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: canvas.width * (frameless ? centerX : 0.68), y: canvas.height * (frameless ? 0.5 : 0.46))
        let x = min(max(center.x - width / 2, margin), canvas.width - width - margin)
        let y = min(max(center.y - height / 2, margin), canvas.height - height - margin)
        return CGRect(x: x, y: y, width: width, height: height).integral
    }

    /// A frameless model goes where the screen is calmest: the sheet slides across the screen (and a little up or down) to the
    /// spot with the fewest busy tiles under it (text, controls, photo detail). Ties keep the usual place, so a calm screen changes
    /// nothing.
    public static func calmest(_ sheet: CGRect, tiles: BackdropTiles, canvas: CGSize) -> CGRect {
        var best = sheet, bestShare = tiles.busyShare(in: sheet, canvas: canvas)
        for fx in stride(from: 0.2, through: 0.8, by: 0.05) {
            for dy in [0.0, -0.08, 0.08] {
                var x = canvas.width * fx - sheet.width / 2, y = sheet.minY + canvas.height * dy
                x = min(max(x, margin), canvas.width - sheet.width - margin)
                y = min(max(y, margin), canvas.height - sheet.height - margin)
                let candidate = CGRect(x: x, y: y, width: sheet.width, height: sheet.height).integral
                let share = tiles.busyShare(in: candidate, canvas: canvas)
                if share < bestShare - 0.03 { best = candidate; bestShare = share }
            }
        }
        return best
    }

    /// The scene for a reply: if one beat carries a `stage3d` mark, the stage, its sheet and its start time (the start of that
    /// beat) are set. Further stage marks are ignored.
    public static func inkScene(width: Int, height: Int, beats: [Beat], lineDurations: [Double]) -> InkScene {
        // A 3D model never appears in silence: it waits for a beat that has narration.
        var beats = StageMergeRepair.apply(SceneRepair.holdSilentStages(beats))
        if Self.frameless { beats = stripCards(beats) }
        var scene = InkScene(width: width, height: height, beats: beats, lineDurations: lineDurations)
        var start = 0.0
        for (index, beat) in beats.enumerated() {
            if var mark = beat.marks.first(where: { $0.kind == "stage3d" }) {
                mark.parts = RingRepair.apply(mark.parts ?? [])
                let storeys = RingStackRepair.apply(mark.parts ?? [])
                if !storeys.stacked.isEmpty { FileHandle.standardError.write(Data("ore: stacked ring storeys: \(storeys.stacked.joined(separator: ", "))\n".utf8)) }
                mark.parts = storeys.parts
                beats = LabelStepRepair.apply(beats, stageBeat: index, parts: mark.parts ?? [])   // labels wait for their part's step
                let (rawParts, keys, identities) = resolvedFull(from: mark)
                let parts = CasingRepair.apply(rawParts)   // closed casings become glass so inner parts and their labels show
                guard !parts.isEmpty else { break }
                // Point every label at the renderer's part number (1...N in part order), whichever way the model named it. A label
                // whose part is not in the stage is dropped (with a logged reason), never drawn pointing at nothing.
                beats = LabelResolver.repair(beats: beats, identities: identities, stageID: mark.stageID, hasStage: true)
                if let cap = Self.maxLabels { beats = capLabels(beats, to: cap) }
                let canvas = CGSize(width: width, height: height)
                // Frameless: the model sits in the middle of the screen, large, wherever the model said it wanted a card.
                var sheet = sheetRect(parts: parts, requested: Self.frameless ? nil : mark.rect, canvas: canvas,
                                      heightFraction: Self.frameless ? 0.95 : 0.5, frameless: Self.frameless)
                // (Not when a reference photo sits beside the model: the model has already moved over for it.)
                if Self.frameless, Self.centerX == 0.5, let tiles = Self.backdropTiles { sheet = calmest(sheet, tiles: tiles, canvas: canvas) }
                beats = SceneRepair.dropEmptyCards(beats, stageRect: mark.rect ?? sheet)
                var hostID: String?
                // If the model drew a card around the model, the card wraps the sheet (title bar above, a small margin
                // around), so a white square never floats inside a much larger card.
                let header: CGFloat = 30, pad: CGFloat = 8
                for b in beats.indices {
                    guard let ci = beats[b].marks.firstIndex(where: { m in
                        m.kind == "card" && !isInfoCard(m) && (mark.cardID.map { m.cardID == $0 } ??
                            (m.rect.map { $0.intersects(mark.rect ?? sheet) || $0.intersects(sheet) } ?? false))
                    }) else { continue }
                    if Self.frameless { beats[b].marks.remove(at: ci); continue }   // no card around a frameless model
                    let top = header
                    var card = CGRect(x: sheet.minX - pad, y: sheet.minY - top - pad, width: sheet.width + 2 * pad, height: sheet.height + top + 2 * pad)
                    // Keep the whole card on the canvas, moving the sheet with it.
                    let dx = max(0, -card.minX) - max(0, card.maxX - canvas.width)
                    let dy = max(0, -card.minY) - max(0, card.maxY - canvas.height)
                    card = card.offsetBy(dx: dx, dy: dy)
                    sheet = sheet.offsetBy(dx: dx, dy: dy)
                    var host = beats[b].marks[ci]
                    host.rect = card
                    host.style = "window"
                    if host.cardID == nil { host.cardID = mark.cardID ?? "stage-sheet" }
                    hostID = host.cardID
                    beats[b].marks[ci] = host
                    break
                }
                scene = InkScene(width: width, height: height, beats: beats, lineDurations: lineDurations)
                // "orbit":0 holds the model still. With `holdOnlyCutaways` (the live app turns it on) models that copy it from the cutaway example onto every object, which left solid
                // objects stuck at a random angle. Only a cutaway (which must face its open side) may hold still; the rest keep turning.
                let holdsCut = parts.contains { ($0.shape?.cut ?? 0) > 0 || $0.shape?.clip != nil || $0.shape?.cutFacing == true }
                let orbit = mark.camera?.orbit.flatMap { (-6...6).contains($0) && ($0 != 0 || holdsCut || !Self.holdOnlyCutaways) ? Float($0) : nil }
                let hasHost = hostID != nil
                let fitModel = mark.camera?.fitModel == true
                scene.stage = StageScene(rect: sheet, cardID: hostID, orbit: orbit, fitSheet: fitModel || !hasHost ? true : nil,
                                         title: mark.text, parts: parts)
                if Self.frameless {
                    scene.stage?.frameless = true
                    scene.stage?.fitSheet = nil
                    scene.stage?.fitModel = true   // fill the space: the product's models are about a third of the screen wide
                    scene.stage?.backing = ModelTone.backing(parts: parts, backdrop: Self.backdropLuminance, tiles: Self.backdropTiles,
                                                              under: sheet, canvas: canvas)
                }
                scene.stage?.fitModel = (fitModel || Self.frameless) ? true : nil
                // Build-up: a part with step k appears when the k-th beat after this one starts (its narration begins). A step whose
                // beat has not arrived yet stays hidden until it does.
                if scene.stage?.parts.contains(where: { ($0.step ?? 0) > 0 }) == true {
                    // The recordings add about one part a second while the sentence runs, not a whole group at once: the parts of
                    // one step are spread over the first three quarters of its beat (at most a second apart).
                    let known = lineDurations.count - index
                    var seen: [Int: Int] = [:], total: [Int: Int] = [:]
                    func named(_ i: Int, step k: Int) -> Bool {   // a part that any beat labels appears with its beat, so the label never leads it
                        let name = scene.stage!.parts[i].name?.lowercased()
                        return beats[index...].contains { $0.marks.contains { $0.kind == "label3d" && (($0.partName?.lowercased()).map { $0 == name } ?? false || $0.partID == i + 1) } }
                    }
                    for i in scene.stage!.parts.indices { if let k = scene.stage!.parts[i].step, k > 0, !named(i, step: k) { total[k, default: 0] += 1 } }
                    // Within a step, parts rise from the ground up (lowest bottom first), so nothing appears floating above
                    // a support that has not been built yet.
                    func bottom(_ i: Int) -> Float {
                        let p = scene.stage!.parts[i], s = p.shape
                        let height = s?.h ?? (s?.size.map { $0.count > 1 ? $0[1] : 0 } ?? 2 * (s?.r ?? 0))
                        return (p.pos?.y ?? 0) - height * (s?.stretch.map { $0.count > 1 ? $0[1] : 1 } ?? 1) / 2
                    }
                    let rising = scene.stage!.parts.indices.sorted { (bottom($0), $0) < (bottom($1), $1) }
                    for i in rising {
                        guard let k = scene.stage!.parts[i].step, k > 0 else { continue }
                        guard k < known else { scene.stage!.parts[i].appearAt = 1e6; continue }
                        let beatStart = lineDurations[index..<(index + k)].reduce(0, +)
                        if named(i, step: k) { scene.stage!.parts[i].appearAt = beatStart + 0.1 + 0.05 * Double(i % 4); continue }
                        let n = Double(total[k] ?? 1), j = Double(seen[k] ?? 0)
                        seen[k, default: 0] += 1
                        let gap = min(1.0, 0.75 * lineDurations[index + k] / n)
                        scene.stage!.parts[i].appearAt = beatStart + 0.25 + j * gap
                    }
                }
                StageSchedule.use(parts: scene.stage?.parts ?? [])
                let found = emitters(from: mark, keys: keys)
                scene.stage?.emitters = found.isEmpty ? nil : found
                scene.stageStart = start
                scene.stageRect = sheet
                break
            }
            start += index < lineDurations.count ? lineDurations[index] : 0
        }
        if scene.stage == nil {
            // No usable stage: labels have nothing to point at and a window card has nothing to hold.
            beats = LabelResolver.repair(beats: beats, identities: [], stageID: nil, hasStage: false)
            beats = SceneRepair.dropEmptyCards(beats, stageRect: nil)
            scene = InkScene(width: width, height: height, beats: beats, lineDurations: lineDurations)
        }
        return scene
    }
}

extension InkScene {
    public func withAgentStage() throws -> InkScene {
        if var stage {
            guard stage.rect == nil, let stageRect else { return self }
            var adapted = self
            stage.rect = stageRect
            stage.fitSheet = true
            adapted.stage = stage
            return adapted
        }
        guard beats.contains(where: { $0.marks.contains { $0.kind == "stage3d" } }) else { return self }
        let durations = lineDurations ?? beats.map { beat in
            beat.marks.dropLast().reduce(0) { $0 + $1.advance } + (beat.marks.last?.duration ?? 0)
        }
        var adapted = StageBuilder.inkScene(width: width, height: height, beats: beats, lineDurations: durations)
        adapted.answerEnd = answerEnd
        adapted.busyRects = busyRects
        adapted.guideAccent = guideAccent
        adapted.guidePaperTint = guidePaperTint
        return adapted
    }
}

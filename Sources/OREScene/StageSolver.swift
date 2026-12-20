import Foundation
import simd

/// Expands compact parts and resolves their rest positions in declaration order.
public enum StageSolver {
    struct Bounds {
        var low: SIMD3<Float>
        var high: SIMD3<Float>
        var center: SIMD3<Float> { (low + high) / 2 }
        var size: SIMD3<Float> { high - low }

        func shifted(_ offset: SIMD3<Float>) -> Self {
            Self(low: low + offset, high: high + offset)
        }

        func union(_ other: Self) -> Self {
            Self(low: simd_min(low, other.low), high: simd_max(high, other.high))
        }
    }

    public static func solve(_ parts: [CompactPart]) -> (parts: [StagePartMotion], warnings: [String]) {
        var solved: [StagePartMotion] = []
        var placements: [String: Bounds] = [:]
        var warnings: [String] = []

        for part in parts {
            let name = part.name.lowercased()
            let firstUseOfName = placements[name] == nil
            let relation = part.relation
            let target = relation.flatMap { placements[$0.target.lowercased()] }
            if let relation, target == nil {
                warnings.append("\(part.name): target '\(relation.target)' must be an earlier part; placed at origin")
            }
            let ringTarget = relation?.kind == "around" ? target : nil
            var pieces = expand(part, around: ringTarget, warnings: &warnings)
            if target != nil, relation?.kind == "attach", part.kind == "limb", part.strings["axis"] == nil, part.lists["axis"] == nil,
               let side = relation?.side, let outward = face(side) {
                pieces[0].shape?.axis = [outward.x, outward.y, outward.z]
            }

            // Lay out each expansion locally before anchoring the entire group to its target.
            var group: Bounds?
            for index in pieces.indices {
                normalizeEndpoints(&pieces[index], warnings: &warnings)
                let local = bounds(pieces[index])
                var position = vector(pieces[index].pos) ?? .zero
                if let group { position.y = group.high.y - local.low.y }
                pieces[index].pos = coordinates(position)
                let placed = local.shifted(position)
                group = group.map { $0.union(placed) } ?? placed
            }
            guard let group else { continue }
            let shift: SIMD3<Float>
            if let relation {
                if let target {
                    shift = translation(relation, part: part, group: group, target: target, warnings: &warnings)
                } else {
                    shift = -(vector(pieces[0].pos) ?? .zero)
                }
            } else if let absolute = vector(part.at) {
                shift = absolute - (vector(pieces[0].pos) ?? .zero)
            } else {
                if part.at != nil { warnings.append("\(part.name): invalid at=; placed at origin") }
                shift = .zero
            }

            for index in pieces.indices {
                pieces[index].pos = coordinates((vector(pieces[index].pos) ?? .zero) + shift)
                let key = (pieces[index].name ?? part.name).lowercased()
                if placements[key] == nil {
                    placements[key] = bounds(pieces[index]).shifted(vector(pieces[index].pos) ?? .zero)
                } else {
                    warnings.append("\(part.name): duplicate part name '\(key)'; references keep the earlier part")
                }
            }
            // A reference to the first piece addresses the whole named expansion.
            if firstUseOfName {
                placements[name] = group.shifted(shift)
            }
            solved += pieces
        }
        return (solved, warnings)
    }

    private static func translation(_ relation: CompactPart.Relation, part: CompactPart, group: Bounds,
                                    target: Bounds, warnings: inout [String]) -> SIMD3<Float> {
        var shift = target.center - group.center
        var contactAxis: Int?
        switch relation.kind {
        case "on": shift.y = target.high.y - group.low.y
        case "under": shift.y = target.low.y - group.high.y
        case "inside": shift.y = target.low.y - group.low.y
        case "around": break
        case "attach":
            guard let side = relation.side, let normal = face(side) else {
                warnings.append("\(part.name): attach needs left, right, top, bottom, front or back; placed at origin")
                return .zero
            }
            contactAxis = contact(normal, group: group, target: target, shift: &shift)
        default:
            warnings.append("\(part.name): unknown relation '\(relation.kind)'; placed at origin")
            return .zero
        }
        if let offset = part.offset, offset.count == 2, offset.allSatisfy(\.isFinite) {
            // Keep offsets along the contacted face, and retain at least edge contact on thin parts.
            for (axis, fraction) in [(0, offset[0]), (2, offset[1])] where axis != contactAxis {
                let requested = shift[axis] + Float(min(max(fraction, -1), 1)) * target.size[axis]
                if relation.kind == "inside", group.size[axis] <= target.size[axis] {
                    shift[axis] = min(max(requested, target.low[axis] - group.low[axis]), target.high[axis] - group.high[axis])
                } else {
                    shift[axis] = min(max(requested, target.low[axis] - group.high[axis]), target.high[axis] - group.low[axis])
                }
            }
        }
        return shift
    }

    private static func contact(_ normal: SIMD3<Float>, group: Bounds, target: Bounds, shift: inout SIMD3<Float>) -> Int {
        let axis = normal.x != 0 ? 0 : (normal.y != 0 ? 1 : 2)
        shift[axis] = normal[axis] > 0 ? target.high[axis] - group.low[axis] : target.low[axis] - group.high[axis]
        return axis
    }

    // Resolve after progressive beats merge, using repaired dimensions and rotations.
    static func position(_ part: StagePart, attachedTo spec: String, keys: [String], parts: [StagePart]) -> SIMD3<Float>? {
        let fields = spec.lowercased().split(separator: ":", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count == 2, !fields[0].isEmpty, let index = keys.firstIndex(of: fields[0]),
              let normal = face(fields[1]) else { return nil }
        let target = bounds(parts[index]).shifted(parts[index].pos ?? .zero)
        let group = bounds(part)
        var shift = target.center - group.center
        _ = contact(normal, group: group, target: target, shift: &shift)
        return shift.x.isFinite && shift.y.isFinite && shift.z.isFinite ? shift : nil
    }

    /// The world point a named endpoint means: the centre of that earlier part, or of one of its faces, plus the offset.
    static func point(_ ref: PartPointRef, keys: [String], parts: [StagePart]) -> SIMD3<Float>? {
        let fields = ref.name.lowercased().split(separator: ":", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = fields.first, !first.isEmpty, let index = keys.lastIndex(of: first), ref.offset.count == 3 else { return nil }
        let target = bounds(parts[index]).shifted(parts[index].pos ?? .zero)
        var p = target.center
        if fields.count == 2 {
            guard let normal = face(fields[1]) else { return nil }
            for axis in 0..<3 where normal[axis] != 0 { p[axis] = normal[axis] > 0 ? target.high[axis] : target.low[axis] }
        }
        p += SIMD3(Float(ref.offset[0]), Float(ref.offset[1]), Float(ref.offset[2]))
        return p.x.isFinite && p.y.isFinite && p.z.isFinite ? p : nil
    }

    // Some replies give a strut's start as its centre. Require both a supporting face
    // at that point and the next joint one full length away before moving anything.
    static func repairStrutOrigins(_ parts: inout [StagePartMotion]) {
        for i in parts.indices.dropFirst().dropLast() {
            let base = parts[i - 1], strut = parts[i], end = parts[i + 1]
            guard ["cyl", "cylinder", "tube", "box"].contains(strut.kind.lowercased()),
                  base.attach == nil, strut.attach == nil, end.attach == nil,
                  strut.shape?.from == nil, strut.shape?.to == nil, strut.rot == nil,
                  strut.shape?.around == nil, strut.shape?.copies == nil, strut.pose == nil,
                  let start = vector(strut.pos), let joint = vector(end.pos) else { continue }
            let size = bounds(strut).size
            let length = size.max()
            guard length.isFinite, length > 0, let axis = (0..<3).first(where: { size[$0] == length }),
                  (0..<3).allSatisfy({ $0 == axis || size[$0] * 3 < length }) else { continue }
            var span = SIMD3<Float>.zero
            span[axis] = joint[axis] > start[axis] ? length : -length
            guard simd_distance(start + span, joint) < length * 0.02 else { continue }
            let support = bounds(base).shifted(vector(base.pos) ?? .zero)
            var anchor = support.center
            anchor[axis] = span[axis] > 0 ? support.high[axis] : support.low[axis]
            if simd_distance(start, anchor) < length * 0.03 {
                parts[i].pos = coordinates(start + span / 2)
            }
        }
    }

    public struct Joint: Decodable {
        public let move: Int
        public let onto: Int
        public let face: String
    }

    public static func face(_ side: String) -> SIMD3<Float>? {
        switch side.lowercased() {
        case "left": return SIMD3(-1, 0, 0)
        case "right": return SIMD3(1, 0, 0)
        case "bottom": return SIMD3(0, -1, 0)
        case "top": return SIMD3(0, 1, 0)
        case "back": return SIMD3(0, 0, -1)
        case "front": return SIMD3(0, 0, 1)
        default: return nil
        }
    }

    private static func expand(_ part: CompactPart, around target: Bounds?, warnings: inout [String]) -> [StagePartMotion] {
        let base = decode(part, warnings: &warnings)
        func number(_ key: String, _ fallback: Float) -> Float {
            guard let value = part.numbers[key], value.isFinite, abs(value) <= 10_000 else { return fallback }
            return Float(value)
        }
        func size(_ key: String, _ fallback: Float) -> Float {
            let value = number(key, fallback)
            guard value > 0 else {
                warnings.append("\(part.name): \(key) must be positive; used \(fallback)")
                return fallback
            }
            return max(value, 1e-3)
        }
        func count(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            let requested = Int(number(key, Float(fallback)).rounded())
            let value = min(max(requested, range.lowerBound), range.upperBound)
            if value != requested { warnings.append("\(part.name): \(key) clamped to \(value)") }
            return value
        }
        func piece(_ kind: String, _ shape: StageShape, index: Int = 0) -> StagePartMotion {
            var output = base
            output.kind = kind
            output.name = index == 0 ? part.name : "\(part.name)_\(index + 1)"
            output.shape = shape
            return output
        }

        var shape = base.shape ?? StageShape()
        let targetRadius = target.map { max($0.size.x, $0.size.z) / 2 }
        switch part.kind {
        case "arcade":
            let n = count("n", 24, 3...256)
            let storeys = count("storeys", 1, 1...32)
            let h = size("h", 1)
            let depth = size("thick", max(shape.d ?? h * 0.2, 1e-3))
            let r = targetRadius.map { $0 + depth / 2 } ?? size("r", 3)
            let halfWidth = r * tan(Float.pi / Float(n))
            let opening = halfWidth * 0.73
            let spring = -h * 0.08
            let rise = h * 0.36
            var outline = [[-halfWidth, -h / 2], [-halfWidth, h / 2], [halfWidth, h / 2],
                           [halfWidth, -h / 2], [opening, -h / 2]]
            for i in 0...8 {
                let angle = Float.pi * Float(i) / 8
                outline.append([opening * cos(angle), spring + rise * sin(angle)])
            }
            outline.append([-opening, -h / 2])
            shape.points = outline
            shape.d = depth
            shape.thick = nil
            shape.around = radial(n, offset: r)
            return (0..<storeys).map { piece("extrude", shape, index: $0) }
        case "tower":
            let storeys = count("storeys", 1, 1...32)
            var radius = size("r", 1)
            let taper = min(max(number("taper", 0.85), 0.1), 1)
            shape.h = size("h", 1)
            if let targetRadius { shape.around = radial(count("n", 8, 3...256), offset: targetRadius + radius) }
            return (0..<storeys).map { index in
                shape.r = radius
                radius = max(radius * taper, 1e-3)
                shape.top = radius
                return piece("frustum", shape, index: index)
            }
        case "bowl":
            let h = size("h", 1)
            let r = size("r", 2)
            let inner = targetRadius ?? min(size("inner", r * 0.45), r * 0.95)
            let outer = targetRadius.map { max(r, $0 * 1.25) } ?? r
            let steps = count("steps", 6, 1...32)
            let dr = (outer - inner) / Float(steps), dy = h / Float(steps)
            var profile: [[Float]] = [[inner, 0]]
            for i in 1...steps {
                let radius = inner + Float(i) * dr
                profile.append([radius, Float(i - 1) * dy])
                profile.append([radius, Float(i) * dy])
            }
            shape.profile = profile
            shape.thick = size("thick", min(dy, dr) * 0.22)
            return [piece("lathe", shape)]
        case "limb":
            let len = size("len", 1.6), r = size("r", 0.2)
            let taper = min(max(number("taper", 0.2), 0.05), 1)
            let n = count("n", 4, 1...32)
            shape.balls = nil
            shape.sticks = (0..<n).map { index in
                let a = Float(index) / Float(n), b = Float(index + 1) / Float(n)
                return [0, len * a, 0, 0, len * b, 0, r * (1 - (1 - taper) * a), r * (1 - (1 - taper) * b)]
            }
            shape.blend = shape.blend ?? min(max(r * 0.5, 0.05), 0.3)
            if let targetRadius {
                if shape.axis == nil { shape.axis = [0, 0, 1] }
                let reach = bounds(piece("blob", shape)).low.z
                shape.around = radial(8, offset: targetRadius - reach)
            }
            return [piece("blob", shape)]
        case "body":
            let r = size("r", 0.7), len = size("len", 2 * r)
            let style = part.strings["shape"]?.lowercased() ?? "egg"
            switch style {
            case "bean":
                shape.balls = [[-r * 0.24, -len * 0.25, 0, r * 0.8], [r * 0.16, 0, 0, r],
                               [-r * 0.24, len * 0.25, 0, r * 0.8]]
            case "cone":
                shape.balls = [[0, -len * 0.28, 0, r], [0, 0, 0, r * 0.64], [0, len * 0.3, 0, r * 0.24]]
            default:
                if style != "egg" { warnings.append("\(part.name): unknown body shape '\(style)'; used egg") }
                shape.balls = [[0, -len * 0.23, 0, r * 0.85], [0, 0, 0, r], [0, len * 0.25, 0, r * 0.64]]
            }
            shape.sticks = nil
            if let targetRadius {
                let reach = bounds(piece("blob", shape)).low.z
                shape.around = radial(count("n", 8, 3...256), offset: targetRadius - reach)
            }
            return [piece("blob", shape)]
        default:
            guard let radius = targetRadius else { return [base] }
            switch part.kind {
            case "tube":
                let outer = shape.r ?? 0.5
                let wall = max(outer - (shape.inner ?? outer * 0.8), 1e-3)
                shape.inner = radius
                shape.r = radius + wall
                shape.top = radius + wall
            case "torus", "ring", "glowring":
                let tube = shape.tube ?? min(0.2, 0.4 * (shape.r ?? 1))
                shape.r = radius + tube
                shape.tube = tube
            default:
                let reach = bounds(base).low.z
                shape.around = radial(count("n", 8, 3...256), offset: radius - reach)
            }
            return [piece(part.kind, shape)]
        }
    }

    private static func decode(_ part: CompactPart, warnings: inout [String]) -> StagePartMotion {
        var fields: [String: Any] = ["kind": part.kind, "name": part.name]
        for (key, value) in part.numbers.sorted(by: { $0.key < $1.key }) {
            guard value.isFinite, abs(value) <= 10_000 else {
                warnings.append("\(part.name): ignored out-of-range \(key)")
                continue
            }
            if ["r", "h", "d", "depth"].contains(key), value <= 0 {
                warnings.append("\(part.name): ignored nonpositive \(key)")
                continue
            }
            if key == "spin" {
                fields[key] = [value]
            } else if key == "open" || key == "dome" {
                fields[key] = value != 0
            } else {
                fields[key] = value
            }
        }
        var spin: StagePartLoop?
        for (key, value) in part.strings.sorted(by: { $0.key < $1.key }) {
            switch key {
            case "spin":
                let tokens = value.split(separator: ":", omittingEmptySubsequences: false)
                if tokens.count == 2, let axis = StageShape.axisVector(String(tokens[0])),
                   let period = Double(tokens[1]), period.isFinite, period > 0 {
                    spin = StagePartLoop(type: "spin", axis: coordinates(axis), period: min(max(period, 0.2), 60))
                } else {
                    warnings.append("\(part.name): invalid spin; expected axis:seconds")
                }
            case "open", "dome", "cut":
                if let flag = Bool(value.lowercased()) { fields[key] = flag }
                else { warnings.append("\(part.name): invalid \(key)=\(value)") }
            case "axis":
                if StageShape.axisVector(value) != nil { fields[key] = value }
                else { warnings.append("\(part.name): invalid axis '\(value)'") }
            case "shape": break // compact high-level subtype, not the renderer's nested shape
            default: fields[key] = value
            }
        }
        let vectors = ["axis", "size", "scale", "rot", "stretch", "clip", "from", "to", "spin"]
        for (key, rows) in part.lists.sorted(by: { $0.key < $1.key }) {
            guard rows.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isFinite && abs($0) <= 10_000 } }) else {
                warnings.append("\(part.name): ignored invalid \(key) list")
                continue
            }
            if vectors.contains(key) {
                let count = key == "clip" ? 4 : (key == "spin" ? 1 : 3)
                guard rows.count == 1, let first = rows.first, first.count == count else {
                    warnings.append("\(part.name): \(key) expects (count) values")
                    continue
                }
                fields[key] = first
            } else {
                fields[key] = rows
            }
        }
        fields["kind"] = part.kind
        fields["name"] = part.name
        fields["step"] = part.step
        let fallback = StagePartMotion(kind: part.kind, name: part.name)
        guard let data = try? JSONSerialization.data(withJSONObject: fields),
              var result = try? JSONDecoder().decode(StagePartMotion.self, from: data) else {
            warnings.append("\(part.name): could not decode parameters; used defaults")
            return fallback
        }
        if let spin {
            result.loop = [spin]
            // The builder reads legacy bob only when there are no explicit loops.
            if let bob = result.bob, bob != 0 {
                result.loop?.append(StagePartLoop(type: "bob", axis: [0, 1, 0], period: 2, amp: min(max(bob, -10), 10)))
            }
        }
        if result.shape == nil { result.shape = defaultShape(part.kind) }
        return result
    }

    private static func defaultShape(_ kind: String) -> StageShape {
        // A parameterless compact primitive still needs a shape for the bounds engine.
        var shape = StageShape()
        switch kind {
        case "box", "roundedbox", "rbox": shape.size = [1, 1, 1]
        case "cyl", "cylinder", "tube", "frustum", "cone", "sphere", "torus", "ring", "glowring", "gear", "capsule", "spring":
            shape.seg = 48
        default: break
        }
        return shape
    }

    private static func radial(_ n: Int, offset: Float) -> StageAround? {
        let json = #"{"n":\#(n),"offset":[0,0,\#(offset)]}"#
        return try? JSONDecoder().decode(StageAround.self, from: Data(json.utf8))
    }

    private static func vector(_ values: [Double]?) -> SIMD3<Float>? {
        guard let values, values.count == 3, values.allSatisfy({ $0.isFinite && abs($0) <= Double(Float.greatestFiniteMagnitude) }) else { return nil }
        return SIMD3(Float(values[0]), Float(values[1]), Float(values[2]))
    }

    private static func coordinates(_ v: SIMD3<Float>) -> [Double] {
        [Double(v.x), Double(v.y), Double(v.z)]
    }

    private static func normalizeEndpoints(_ motion: inout StagePartMotion, warnings: inout [String]) {
        guard let shape = motion.shape,
              (shape.from != nil && shape.to != nil) || ["pipe", "arrow"].contains(motion.kind) else { return }
        let repaired = StageRepair.apply(StagePart(kind: motion.kind, rot: vector(motion.rot), shape: shape))
        motion.shape = repaired.part.shape
        motion.pos = repaired.part.pos.map(coordinates)
        motion.rot = repaired.part.rot.map(coordinates)
        warnings += repaired.warnings
    }

    private static func bounds(_ motion: StagePartMotion) -> Bounds {
        let part = StageRepair.apply(StagePart(kind: motion.kind, scale: vector(motion.scale),
                                                rot: vector(motion.rot), shape: motion.shape)).part
        return bounds(part)
    }

    private static func bounds(_ part: StagePart) -> Bounds {
        guard let approximate = StageRepair.approximateBounds(of: part) else {
            return profileBounds(kind: part.kind, shape: part.shape ?? StageShape())
        }
        let result = Bounds(low: approximate.low, high: approximate.high)
        guard let rot = part.rot, rot != .zero else { return result }
        let radians = rot * (.pi / 180)
        let turn = simd_quatf(angle: radians.y, axis: SIMD3(0, 1, 0))
            * simd_quatf(angle: radians.x, axis: SIMD3(1, 0, 0))
            * simd_quatf(angle: radians.z, axis: SIMD3(0, 0, 1))
        var rotated = Bounds(low: SIMD3(repeating: .infinity), high: SIMD3(repeating: -.infinity))
        for corner in 0..<8 {
            let p = turn.act(SIMD3(corner & 1 == 0 ? result.low.x : result.high.x,
                                   corner & 2 == 0 ? result.low.y : result.high.y,
                                   corner & 4 == 0 ? result.low.z : result.high.z))
            rotated = rotated.union(Bounds(low: p, high: p))
        }
        return rotated
    }

    static func profileBounds(kind: String, shape: StageShape) -> Bounds {
        let fallback = SIMD3(shape.w ?? 1, shape.h ?? 1, shape.d ?? 1) / 2
        var result = Bounds(low: SIMD3(repeating: .infinity), high: SIMD3(repeating: -.infinity))
        func include(_ p: SIMD3<Float>, radius: Float = 0) {
            result = result.union(Bounds(low: p - radius, high: p + radius))
        }
        switch kind {
        case "extrude", "prism":
            let depth = max(shape.d ?? shape.h ?? 0.3, 1e-3) / 2
            for row in shape.points ?? [] where row.count >= 2 {
                include(SIMD3(row[0], row[1], -depth))
                include(SIMD3(row[0], row[1], depth))
            }
        case "blob":
            for row in shape.balls ?? [] where row.count == 4 && row[3] > 0 {
                include(SIMD3(row[0], row[1], row[2]), radius: row[3])
            }
            for row in shape.sticks ?? [] where row.count == 8 && row[6] > 0 && row[7] > 0 {
                include(SIMD3(row[0], row[1], row[2]), radius: row[6])
                include(SIMD3(row[3], row[4], row[5]), radius: row[7])
            }
        default: break
        }
        return result.low.x.isFinite ? result : Bounds(low: -simd_abs(fallback), high: simd_abs(fallback))
    }
}

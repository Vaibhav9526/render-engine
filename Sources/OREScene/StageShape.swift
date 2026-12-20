import Foundation
import simd

fileprivate struct Key: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Physical parameters of a 3D part, in world units. Mirrors the generator recipe of the reference product: a part is built at
/// its final size from these numbers, `scale` stays a uniform multiplier, and uneven sizing goes through `stretch`.
/// Every field is optional and decoded leniently (a bad value is dropped, never thrown), so old JSON keeps working.
public struct StageShape: Codable, Equatable {
    /// box: `size` [w,h,d] (or w/h/d)
    public var size: [Float]?
    public var w: Float?
    public var h: Float?
    public var d: Float?
    public var r: Float?
    /// Top radius of a cylinder or frustum (0 = a cone point).
    public var top: Float?
    /// Inner radius of a tube.
    public var inner: Float?
    /// Minor radius of a torus.
    public var tube: Float?
    public var wire: Float?
    public var tooth: Float?
    public var hole: Float?
    public var bevel: Float?
    /// Rounded forms: relative taper, lateral bend in world units, and total twist in degrees.
    public var taper: Float?
    public var bend: Float?
    public var twist: Float?
    public var head: Float?
    public var headR: Float?
    /// Part-local inward shell thickness.
    public var thick: Float?
    public var arc: Float?
    public var seg: Int?
    public var teeth: Int?
    public var coils: Float?
    public var open: Bool?
    public var dome: Bool?
    public var profile: [[Float]]?
    public var points: [[Float]]?
    public var balls: [[Float]]?
    public var sticks: [[Float]]?
    public var blend: Float?
    public var detail: Int?
    /// Local half-space [nx, ny, nz, d]. Keep points where n · p <= d.
    public var clip: [Float]?
    /// Corresponding perimeter points on successive +y cross sections, with no repeated closing point.
    public var sections: [[[Float]]]?
    /// Direction the part's long axis points (default +y). Accepts "x", "-z", or a vector.
    public var axis: [Float]?
    public var stretch: [Float]?
    public var from: [Float]?
    public var to: [Float]?
    public var around: StageAround?
    public var copies: StageCopies?
    /// Degrees of a revolved part that are cut away (a half-section is 180). `true` means 180.
    public var cut: Float?
    /// Direction of the removed wedge, in degrees around the axis (0 = +x, 90 = +z).
    public var cutAt: Float?
    /// Section through the selected walls’ shared centre perpendicular to the current camera.
    public var cutFacing: Bool?
    /// Set once the engine-style repairs ran, so they never run twice.
    public var repaired: Bool?

    public init() {}

    fileprivate static func vector(_ c: KeyedDecodingContainer<Key>, _ name: String) -> [Float]? {
        if let v = try? c.decodeIfPresent([Float].self, forKey: Key(name)), v.allSatisfy({ $0.isFinite }) { return v }
        if let s = try? c.decodeIfPresent(String.self, forKey: Key(name)) { return StageShape.axisVector(s).map { [$0.x, $0.y, $0.z] } }
        return nil
    }

    /// "x", "-z", "+y" to a unit vector.
    public static func axisVector(_ text: String) -> SIMD3<Float>? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        let sign: Float = t.hasPrefix("-") ? -1 : 1
        switch t.trimmingCharacters(in: CharacterSet(charactersIn: "+-")) {
        case "x": return SIMD3(sign, 0, 0)
        case "y": return SIMD3(0, sign, 0)
        case "z": return SIMD3(0, 0, sign)
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: Key.self) else { return }
        func f(_ k: String) -> Float? { (try? c.decodeIfPresent(Float.self, forKey: Key(k))).flatMap { $0 }.flatMap { $0.isFinite ? $0 : nil } }
        func i(_ k: String) -> Int? { f(k).flatMap { Int(exactly: $0.rounded()) } }
        func b(_ k: String) -> Bool? { (try? c.decodeIfPresent(Bool.self, forKey: Key(k))).flatMap { $0 } }
        func m(_ k: String) -> [[Float]]? {
            (try? c.decodeIfPresent([[Float]].self, forKey: Key(k))).flatMap { $0 }.flatMap { $0.allSatisfy { $0.allSatisfy(\.isFinite) } ? $0 : nil }
        }
        size = StageShape.vector(c, "size")
        w = f("w"); h = f("h"); d = f("d") ?? f("depth"); r = f("r"); top = f("top"); inner = f("inner"); tube = f("tube")
        wire = f("wire"); tooth = f("tooth"); hole = f("hole"); bevel = f("bevel") ?? f("round")
        taper = f("taper"); bend = f("bend"); twist = f("twist")
        head = f("head"); headR = f("headR"); thick = f("thick") ?? (c.contains(Key("thick")) ? 0 : nil); arc = f("arc")
        seg = i("seg"); teeth = i("teeth"); coils = f("coils"); open = b("open"); dome = b("dome")
        profile = m("profile"); points = m("points")
        // Preserve invalid new fields as invalid shapes so the kernel can warn at the build entry.
        func rows(_ name: String) -> [[Float]]? {
            let key = Key(name)
            guard c.contains(key) else { return nil }
            guard var list = try? c.nestedUnkeyedContainer(forKey: key) else { return [[]] }
            var result: [[Float]] = []
            while !list.isAtEnd, result.count <= 64 {
                guard let item = try? list.superDecoder() else { break }
                result.append((try? item.singleValueContainer().decode([Float].self)) ?? [])
            }
            return result
        }
        balls = rows("balls")
        sticks = rows("sticks")
        clip = (try? c.decode([Float].self, forKey: Key("clip"))) ?? (c.contains(Key("clip")) ? [] : nil)
        blend = f("blend") ?? (c.contains(Key("blend")) ? 0 : nil)
        detail = i("detail") ?? (c.contains(Key("detail")) ? 0 : nil)
        sections = try? c.decodeIfPresent([[[Float]]].self, forKey: Key("sections"))
        if sections == nil, let rings = m("rings") {
            sections = Self.loftRings(rings, flutes: i("flutes") ?? 0, relief: f("relief") ?? 0.05)
        }
        axis = StageShape.vector(c, "axis")
        stretch = StageShape.vector(c, "stretch")
        from = StageShape.vector(c, "from"); to = StageShape.vector(c, "to")
        around = try? c.decodeIfPresent(StageAround.self, forKey: Key("around"))
        copies = try? c.decodeIfPresent(StageCopies.self, forKey: Key("copies"))
        if let t = try? c.decodeIfPresent(Bool.self, forKey: Key("cut")) { cut = t ? 180 : nil } else { cut = f("cut") }
        cutAt = f("cutAt")
        cutFacing = b("cutFacing") == true && clip == nil && cut == nil ? true : nil
        repaired = b("repaired")
    }

    public var isEmpty: Bool { self == StageShape() }

    /// Curved solids share one closed latitude grid. Coincident pole samples share an axial normal.
    public func roundedSections(_ kind: String) -> [[SIMD3<Float>]] {
        let dims = size.flatMap { $0.count == 3 && $0.allSatisfy(\.isFinite) ? $0 : nil }
            ?? [w ?? 1, h ?? 1, d ?? (kind == "blade" ? 0.15 : 1)]
        let half = simd_max(SIMD3(dims[0], dims[1], dims[2]) * 0.5, SIMD3(repeating: 0.001))
        let slope = min(0.75, max(-0.75, taper ?? (kind == "ovoid" ? 0.3 : 0)))
        let bow = min(half.y, max(-half.y, bend ?? 0))
        let turn = min(180, max(-180, twist ?? 0)) * .pi / 360
        let sides = kind == "cushion" ? 96 : 64, rows = kind == "cushion" ? 64 : 40
        let circle = (0..<sides).map { i -> SIMD2<Float> in
            let a = Float(i) * 2 * .pi / Float(sides)
            return SIMD2(cos(a), sin(a))
        }
        return (0...rows).map { i in
            let a = Float(i) * .pi / Float(rows)
            let y = -cos(a), width = sin(a)
            if i == 0 || i == rows { return Array(repeating: SIMD3(0, y * half.y, 0), count: sides) }
            let c = cos(turn * y), s = sin(turn * y)
            return circle.map { point in
                var v = SIMD3(point.x * width, y, point.y * width)
                if kind == "cushion" {
                    // Project the unit sphere onto a sixth-power superellipsoid.
                    let square = v * v
                    v /= pow(simd_reduce_add(square * square * square), 1 / Float(6))
                } else {
                    v.x *= 1 - slope * y
                    v.z *= 1 - slope * y
                    if kind == "blade" { v.x *= 0.35 + 0.65 * width }
                }
                v *= half
                return SIMD3(c * v.x - s * v.z + bow * width * width, v.y, s * v.x + c * v.z)
            }
        }
    }

    /// Cross sections along Y. Each ellipse has its own radii, centre and rotation.
    static func loftRings(_ rows: [[Float]], flutes: Int, relief: Float) -> [[[Float]]]? {
        guard (2...64).contains(rows.count), (0...32).contains(flutes), (0...0.35).contains(relief),
              rows.allSatisfy({ (3...6).contains($0.count) && $0[1] > 0 && $0[2] > 0 }),
              zip(rows, rows.dropFirst()).allSatisfy({ $0[0] < $1[0] }) else { return nil }
        // Interpolate the dimensions before rotating. Joining opposite vertices directly pinches a half-turn shut.
        let keys = rows.map { $0 + Array(repeating: Float.zero, count: 6 - $0.count) }
        let steps = min(24, 63 / (keys.count - 1))
        func slope(_ i: Int, _ k: Int) -> Float {
            let a = max(0, i - 1), b = min(keys.count - 1, i + 1)
            if a == i || b == i { return (keys[b][k] - keys[a][k]) / (keys[b][0] - keys[a][0]) }
            let left = (keys[i][k] - keys[a][k]) / (keys[i][0] - keys[a][0])
            let right = (keys[b][k] - keys[i][k]) / (keys[b][0] - keys[i][0])
            return left.sign == right.sign ? (left.sign == .minus ? -1 : 1) * min(abs(left), abs(right)) : 0
        }
        let sides = flutes == 0 ? 64 : flutes * min(16, 128 / flutes)
        let contour = (0..<sides).map { index -> SIMD2<Float> in
            let a = Float(index) * 2 * .pi / Float(sides)
            let radius = flutes == 0 ? 1 : 1 + relief * cos(a * Float(flutes))
            return SIMD2(cos(a), sin(a)) * radius
        }
        var sections: [[[Float]]] = []
        for sample in 0...((keys.count - 1) * steps) {
            let i = min(sample / steps, keys.count - 2)
            let a = keys[i], b = keys[i + 1]
            let t = Float(sample - i * steps) / Float(steps), u = 1 - t
            let dy = b[0] - a[0]
            var row = a
            row[0] = a[0] + t * dy
            for k in 1...5 {
                let tangent = u * slope(i, k) - t * slope(i + 1, k)
                row[k] = a[k] + (b[k] - a[k]) * t * t * (3 - 2 * t) + dy * t * u * tangent
            }
            let x = row[3], z = row[4]
            let angle = row[5] * (.pi / 180)
            let c = cos(angle), s = sin(angle)
            var ring: [[Float]] = []
            for point in contour {
                let u = row[1] * point.x, v = row[2] * point.y
                ring.append([x + c * u - s * v, row[0], z + s * u + c * v])
            }
            sections.append(ring)
        }
        return sections
    }

    public var loftSections: [[SIMD3<Float>]]? {
        guard let sections, (2...64).contains(sections.count), let count = sections.first?.count,
              (3...128).contains(count) else { return nil }
        guard sections.allSatisfy({ ring in
            ring.count == count && ring.allSatisfy { $0.count == 3 && $0.allSatisfy(\.isFinite) }
        }) else { return nil }
        return sections.map { ring in ring.map { SIMD3($0[0], $0[1], $0[2]) } }
    }
}

/// `n` radial copies of a part about an axis (fan and turbine blades). The part is moved by `offset` first, then turned.
public struct StageAround: Codable, Equatable {
    public var n: Int
    public var axis: [Float]?
    public var offset: [Float]?
    /// Pitch of each copy about its own radial direction, in degrees.
    public var twist: Float?

    public init(from decoder: Decoder) throws {
        if let whole = try? decoder.singleValueContainer().decode(Int.self) { n = whole; return }
        let c = try decoder.container(keyedBy: Key.self)
        let count = (try? c.decodeIfPresent(Float.self, forKey: Key("n"))) ?? nil
        n = Int((count ?? 8).rounded())
        axis = StageShape.vector(c, "axis")
        offset = (try? c.decodeIfPresent([Float].self, forKey: Key("offset"))) ?? nil
        twist = (try? c.decodeIfPresent(Float.self, forKey: Key("twist"))) ?? nil
    }
}

/// A linear array: `n` copies, each `step` further along.
public struct StageCopies: Codable, Equatable {
    public var n: Int
    public var step: [Float]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let count = (try? c.decodeIfPresent(Float.self, forKey: Key("n"))) ?? nil
        n = Int((count ?? 2).rounded())
        step = (try? c.decodeIfPresent([Float].self, forKey: Key("step"))) ?? [0.3, 0, 0]
    }
}

/// The repairs the reference engine performs on a model's mistakes, plus a size estimate for sheet layout. Nothing here throws.
public enum StageRepair {
    private static func euler(_ degrees: SIMD3<Float>) -> simd_quatf {
        let r = degrees * (.pi / 180)
        return simd_quatf(angle: r.y, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: r.x, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: r.z, axis: SIMD3(0, 0, 1))
    }

    private static func vec(_ v: [Float]?) -> SIMD3<Float>? {
        guard let v, v.count >= 3, v.prefix(3).allSatisfy({ $0.isFinite }) else { return nil }
        return SIMD3(v[0], v[1], v[2])
    }

    /// Repairs a part: turns a double rotation into one, remaps right-angle stretch, stands `from`/`to` parts between their end
    /// points, and re-centres arrows and pipes on the middle of their points. Idempotent.
    public static func apply(_ part: StagePart) -> (part: StagePart, warnings: [String]) {
        guard var s = part.shape, s.repaired != true else { return (part, []) }
        var p = part
        var warnings: [String] = []
        let kind = part.kind.lowercased()
        // from/to: a cylinder, capsule, cone or tube between two points sets its own centre, length and axis.
        if ["cyl", "cylinder", "capsule", "cone", "tube", "frustum"].contains(kind), let a = vec(s.from), let b = vec(s.to), simd_distance(a, b) > 1e-5 {
            let d = b - a, length = simd_length(d)
            let mid = (a + b) / 2
            p.pos = mid
            // Rotate radial endpoints about the array axis, not about the middle of the first copy.
            if var ring = s.around, ring.n > 1, (ring.offset ?? []).allSatisfy({ $0 == 0 }) {
                let axis = vec(ring.axis) ?? SIMD3<Float>(0, 1, 0)
                if simd_length(axis) > 1e-6 {
                    let unit = simd_normalize(axis)
                    let center = unit * simd_dot(unit, mid)
                    let radial = mid - center
                    if simd_length(radial) > 1e-5 && abs(simd_dot(simd_normalize(radial), d / length)) > 0.98 {
                        p.pos = center
                        ring.offset = [radial.x, radial.y, radial.z]
                        s.around = ring
                    }
                }
            }
            s.axis = [d.x / length, d.y / length, d.z / length]
            if kind == "capsule" { s.h = max(length - 2 * (s.r ?? 0.3), 0.001) } else { s.h = length }
            if p.rot != nil, p.rot != .zero { warnings.append("rot ignored: a from/to part is already turned to run between its end points"); p.rot = nil }
            s.from = nil; s.to = nil
        }
        // Turned twice (axis and rot): when rot alone already lays the part along its axis, draw it turned once.
        if let axis = vec(s.axis), simd_length(axis) > 1e-6, let rot = p.rot, rot != .zero {
            let along = euler(rot).act(SIMD3(0, 1, 0))
            if abs(simd_dot(along, simd_normalize(axis))) > 0.98 {
                s.axis = nil
                warnings.append("turned the same way by axis and rot; drew it turned once")
            }
        }
        // Right-angle rotations: the model's stretch is in world axes; map it onto the part's own axes.
        if let st = vec(s.stretch), let rot = p.rot, rot != .zero,
           [rot.x, rot.y, rot.z].allSatisfy({ abs($0 / 90 - ($0 / 90).rounded()) < 0.01 }) {
            let q = euler(rot)
            var mapped = SIMD3<Float>(0, 0, 0)
            for i in 0..<3 {
                var e = SIMD3<Float>(0, 0, 0)
                e[i] = 1
                let world = q.act(e)           // where local axis i points in the world
                // Each local axis lines up with exactly one world axis at right angles, so this picks that axis' stretch.
                let j = [abs(world.x), abs(world.y), abs(world.z)].enumerated().max { $0.element < $1.element }!.offset
                mapped[i] = st[j]
            }
            if mapped != st { warnings.append("stretch remapped to the part's own axes after a right-angle rotation") }
            s.stretch = [mapped.x, mapped.y, mapped.z]
        }
        // Arrows and pipes stand at the middle of their points.
        if ["arrow", "pipe", "sweep"].contains(kind), var pts = s.points?.filter({ $0.count >= 3 }), pts.count >= 2 {
            pts = Array(pts.prefix(200))
            var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
            for q in pts { let v = SIMD3(q[0], q[1], q[2]); lo = simd_min(lo, v); hi = simd_max(hi, v) }
            let c = (lo + hi) / 2
            s.points = pts.map { [$0[0] - c.x, $0[1] - c.y, $0[2] - c.z] }
            p.pos = (p.pos ?? .zero) + c
        }
        if let n = s.seg { s.seg = min(max(n, 3), 128) }
        s.repaired = true
        p.shape = s
        return (p, warnings)
    }

    /// Approximate axis-aligned bounds of a parametric part about its own origin, before its own `rot`, as the generators build it
    /// (a lathe sits where its profile puts it, an arrow where its points put it, copies and rings extend from their start). Used for
    /// sheet layout and checked against the real meshes in the self-tests; the renderer frames and tests occlusion on the real mesh.
    /// A cut (partial revolve) keeps the full bounds, so this may be larger than the mesh but never smaller.
    public static func approximateBounds(of part: StagePart) -> (low: SIMD3<Float>, high: SIMD3<Float>)? {
        guard let s = part.shape, !s.isEmpty else { return nil }
        let kind = part.kind.lowercased()
        var lo: SIMD3<Float>, hi: SIMD3<Float>
        let r = s.r ?? 0.5
        func centred(_ size: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) { (-size / 2, size / 2) }
        switch kind {
        case "box", "roundedbox", "rbox":
            let size = vec(s.size) ?? SIMD3(s.w ?? 1, s.h ?? 1, s.d ?? 1)
            (lo, hi) = centred(simd_abs(size))
        case "cyl", "cylinder", "cone", "frustum", "tube":
            let wide = max(r, kind == "cone" ? 0 : (kind == "frustum" ? (s.top ?? r * 0.5) : (s.top ?? r)))
            (lo, hi) = centred(SIMD3(2 * wide, s.h ?? 1, 2 * wide))
        case "sphere", "hemisphere":
            (lo, hi) = kind == "hemisphere" || s.dome == true ? (SIMD3(-r, 0, -r), SIMD3(r, r, r)) : centred(SIMD3(repeating: 2 * r))
        case "torus", "ring", "glowring":
            let big = s.r ?? 1, t = s.tube ?? min(0.2, 0.4 * big)
            (lo, hi) = centred(SIMD3(2 * (big + t), 2 * t, 2 * (big + t)))
        case "capsule":
            let cr = s.r ?? 0.3
            (lo, hi) = centred(SIMD3(2 * cr, (s.h ?? 1) + 2 * cr, 2 * cr))
        case "gear":
            let gr = s.r ?? 1
            (lo, hi) = centred(SIMD3(2 * gr, s.w ?? 0.3, 2 * gr))
        case "spring":
            let sr = max(s.r ?? 0.5, s.wire ?? 0.06) + (s.wire ?? 0.06)
            (lo, hi) = centred(SIMD3(2 * sr, s.h ?? 2, 2 * sr))
        case "lathe":
            let pts = (s.profile ?? []).filter { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite }
            guard !pts.isEmpty else { return nil }
            let mr = pts.map { max($0[0], 0) }.max() ?? 0.5
            lo = SIMD3(-mr, pts.map { $0[1] }.min() ?? 0, -mr)
            hi = SIMD3(mr, pts.map { $0[1] }.max() ?? 0, mr)
        case "extrude", "prism", "blob":
            let envelope = StageSolver.profileBounds(kind: kind, shape: s)
            lo = envelope.low
            hi = envelope.high
        case "loft", "ovoid", "blade", "cushion":
            guard let sections = kind == "loft" ? s.loftSections : s.roundedSections(kind) else { return centred(SIMD3(repeating: 1)) }
            lo = SIMD3(repeating: .infinity); hi = -lo
            for section in sections {
                for point in section { lo = simd_min(lo, point); hi = simd_max(hi, point) }
            }
        case "arrow", "pipe", "sweep":
            let pts = (s.points ?? []).filter { $0.count >= 3 }
            guard pts.count >= 2 else { return nil }
            lo = SIMD3(repeating: .infinity); hi = -lo
            for q in pts { let v = SIMD3(q[0], q[1], q[2]); lo = simd_min(lo, v); hi = simd_max(hi, v) }
            // The generators stand arrows and pipes on the middle of their points (see `apply`).
            let c = (lo + hi) / 2
            let radius = max(s.r ?? 0.1, kind == "sweep" ? s.top ?? 0 : 0)
            lo = lo - c - SIMD3(repeating: radius); hi = hi - c + SIMD3(repeating: radius)
        default: return nil
        }
        func transform(_ f: (SIMD3<Float>) -> SIMD3<Float>) {
            var l = SIMD3<Float>(repeating: .infinity), h = -l
            for i in 0..<8 {
                let p = f(SIMD3(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z))
                l = simd_min(l, p); h = simd_max(h, p)
            }
            lo = l; hi = h
        }
        if let a = vec(s.axis), simd_length(a) > 1e-6, abs(simd_normalize(a).y - 1) > 1e-5 {
            let q = simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(a))
            transform { q.act($0) }
        }
        if let a = s.around, a.n > 1 {
            // Turn one copy (twisted, then offset) through a full revolution: the ring's bounds are those of its swept points.
            let offset = vec(a.offset) ?? .zero
            var axis = SIMD3<Float>(0, 1, 0)
            if let v = vec(a.axis), simd_length(v) > 1e-6 { axis = simd_normalize(v) }
            var radial = simd_length(offset) > 1e-6 ? simd_normalize(offset) : simd_cross(axis, SIMD3(0, 0, 1))
            if simd_length(radial) < 1e-6 { radial = SIMD3(1, 0, 0) }
            let twist = simd_quatf(angle: (a.twist ?? 0) * .pi / 180, axis: simd_normalize(radial))
            let n = min(max(a.n, 1), 256)
            var l = SIMD3<Float>(repeating: .infinity), h = -l
            for k in 0..<n {
                let turn = simd_quatf(angle: 2 * .pi * Float(k) / Float(n), axis: axis)
                for i in 0..<8 {
                    let p = turn.act(twist.act(SIMD3(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z)) + offset)
                    l = simd_min(l, p); h = simd_max(h, p)
                }
            }
            lo = l; hi = h
        }
        if let c = s.copies, c.n > 1, let step = vec(c.step) {
            let end = step * Float(min(c.n, 256) - 1)
            lo = simd_min(lo, lo + end); hi = simd_max(hi, hi + end)
        }
        // Stretch after the ring and the copies, as the generators do (a stretched ring is an oval, not a ring of squashed copies).
        if let st = vec(s.stretch), simd_abs(st).min() > 1e-4 { transform { $0 * st } }
        // `scale` multiplies each axis; a shaped part with an uneven scale is stretched by the rest after the uniform multiple.
        let sc = part.scale ?? SIMD3(repeating: 1)
        let a = lo * sc, b = hi * sc
        return (simd_min(a, b), simd_max(a, b))
    }

    /// Approximate full size of a part along x, y, z before its own rotation (see `approximateBounds`).
    public static func approximateSize(of part: StagePart) -> SIMD3<Float>? {
        approximateBounds(of: part).map { $0.high - $0.low }
    }
}

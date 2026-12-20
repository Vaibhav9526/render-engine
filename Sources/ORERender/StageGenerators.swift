import Foundation
import OREScene
import simd

// MARK: - Mesh helpers

extension MeshData {
    var vertexCount: Int { vertices.count / 6 }

    mutating func append(_ other: MeshData) {
        let base = UInt32(vertexCount)
        vertices += other.vertices
        indices += other.indices.map { $0 + base }
    }

    /// Positions go through `m`; normals through its inverse transpose and are renormalised, so a uniform or uneven scale never
    /// leaves a wrong normal behind. A mirroring transform re-winds the triangles.
    func transformed(_ m: float4x4) -> MeshData {
        let lin = simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        let normalMatrix = lin.inverse.transpose
        var out = MeshData()
        out.vertices.reserveCapacity(vertices.count)
        for i in stride(from: 0, to: vertices.count, by: 6) {
            let p = m * SIMD4(vertices[i], vertices[i + 1], vertices[i + 2], 1)
            var n = normalMatrix * SIMD3(vertices[i + 3], vertices[i + 4], vertices[i + 5])
            let l = simd_length(n)
            n = l > 1e-12 ? n / l : SIMD3(0, 1, 0)
            out.vertices += [p.x, p.y, p.z, n.x, n.y, n.z]
        }
        out.batches = batches
        out.indices = indices
        if simd_determinant(lin) < 0 {
            for t in stride(from: 0, to: out.indices.count - 2, by: 3) { out.indices.swapAt(t + 1, t + 2) }
        }
        return out
    }

    /// Axis-aligned bounds of the positions.
    var bounds: (low: SIMD3<Float>, high: SIMD3<Float>) {
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        for i in stride(from: 0, to: vertices.count, by: 6) {
            let p = SIMD3(vertices[i], vertices[i + 1], vertices[i + 2])
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
        }
        return (lo, hi)
    }
}

// MARK: - Generators

/// Builds every part at its FINAL size in world units, from physical parameters (the reference product's approach), so a
/// bevel radius, a wall thickness or a tooth depth stays what the model asked for. `scale` is a uniform multiplier; uneven sizing
/// is `stretch`, baked into the mesh after the build.
enum StageGenerators {
    static let maxVertices = 120_000
    static let maxTotalVertices = 600_000

    struct Built {
        var mesh: MeshData
        /// Uniform scale to apply on top of the mesh.
        var uniform: Float
    }

    /// Cache key: two parts with the same key share one mesh.
    static func key(_ part: StagePart) -> String {
        let kind = part.kind.lowercased()
        let shape = part.shape.flatMap { $0.isEmpty ? nil : $0 }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let encoded = shape.flatMap { try? encoder.encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let scale = part.scale ?? SIMD3(repeating: 1)
        // A shaped part with an even scale shares its mesh whatever the scale; the scale is applied by the stage.
        let even = shape != nil && abs(scale.x) == abs(scale.y) && abs(scale.y) == abs(scale.z) && scale.x > 0
        return "\(kind)|\(encoded)|\(even ? "u" : "\(scale.x),\(scale.y),\(scale.z)")"
    }

    /// The uniform scale the stage applies on top of the built mesh.
    static func uniform(_ part: StagePart) -> SIMD3<Float> {
        guard let shape = part.shape, !shape.isEmpty else { return SIMD3(repeating: 1) }
        let s = part.scale ?? SIMD3(repeating: 1)
        return SIMD3(repeating: max(abs(s.x), abs(s.y), abs(s.z), 1e-6))
    }

    static func build(_ source: StagePart) -> Built {
        let part = StageRepair.apply(source).part
        let kind = part.kind.lowercased()
        let scale = part.scale ?? SIMD3(repeating: 1)
        if let shape = part.shape, !shape.isEmpty {
            // Uniform multiplier, with any unevenness the model wrote moved into the mesh as a stretch.
            let u = max(abs(scale.x), abs(scale.y), abs(scale.z), 1e-6)
            var mesh = shaped(kind, shape)
            let extra = SIMD3(repeating: u) == simd_abs(scale) && scale.x > 0 && scale.y > 0 && scale.z > 0 ? SIMD3<Float>(repeating: 1) : scale / u
            if extra != SIMD3(repeating: 1) { mesh = mesh.transformed(Mat.scale(extra)) }
            return Built(mesh: mesh, uniform: u)
        }
        return Built(mesh: legacy(kind, scale), uniform: 1)
    }

    // MARK: Legacy parts: the old unit shapes, now built at their final size

    static func legacy(_ kind: String, _ scale: SIMD3<Float>) -> MeshData {
        let size = SIMD3(max(abs(scale.x), 1e-4), max(abs(scale.y), 1e-4), max(abs(scale.z), 1e-4))
        let sign = SIMD3<Float>(scale.x < 0 ? -1 : 1, scale.y < 0 ? -1 : 1, scale.z < 0 ? -1 : 1)
        var s = StageShape()
        let wide = max(size.x, size.z)
        let across = SIMD3<Float>(size.x / wide, 1, size.z / wide)      // x/z unevenness as a stretch of the round part
        var stretch: SIMD3<Float>?
        let bevelCap: (Float, Float) -> Float = { r, h in min(0.04, 0.2 * min(r, h)) }
        switch kind {
        case "cushion", "blade", "ovoid":
            s.size = [size.x, size.y, kind == "blade" ? 0.15 * size.z : size.z]
        case "sweep":
            s.r = 0.1
            stretch = size
        case "box", "roundedbox":
            s.size = [size.x, size.y, size.z]
            s.bevel = min(0.04, 0.3 * min(size.x, size.y, size.z))
        case "cyl", "cylinder":
            s.r = wide / 2; s.h = size.y; s.bevel = bevelCap(wide / 2, size.y); stretch = across
        case "cone":
            s.r = wide / 2; s.top = 0.07 * wide / 2; s.h = size.y; s.bevel = bevelCap(wide / 2, size.y); stretch = across
        case "frustum":
            s.r = wide / 2; s.top = wide / 4; s.h = size.y; s.bevel = bevelCap(wide / 2, size.y); stretch = across
        case "tube":
            s.r = wide / 2; s.inner = 0.68 * wide / 2; s.h = size.y; s.bevel = bevelCap(wide / 2 * 0.32, size.y); stretch = across
        case "sphere":
            s.r = wide / 2; stretch = SIMD3(across.x, size.y / wide, across.z)
        case "hemisphere":
            s.r = wide / 2; s.dome = true; stretch = SIMD3(across.x, size.y / wide, across.z)
        case "capsule":
            let r = min(0.25 * wide, size.y / 2)
            s.r = r; s.h = max(size.y - 2 * r, 1e-4); stretch = across
        case "torus":
            s.r = 0.36 * size.x; s.tube = 0.14 * size.x; stretch = SIMD3(1, size.y / size.x, size.z / size.x)
        case "gear":
            s.teeth = 12; s.r = wide / 2; s.tooth = 0.24 * wide / 2; s.w = 0.2 * size.y; stretch = across
        case "spring":
            s.r = 0.35 * wide; s.h = size.y; s.wire = 0.05 * min(wide, size.y); s.coils = 3.5; stretch = across
        case "wedge", "pipe", "piston", "valve", "vase":
            // Fixed profile shapes keep their unit mesh; it is scaled once, here, into its final size.
            let unit = MeshFactory.make(kind) ?? MeshFactory.roundedBox()
            return unit.transformed(Mat.scale(scale))
        default:
            s.size = [size.x, size.y, size.z]
            s.bevel = min(0.04, 0.3 * min(size.x, size.y, size.z))
        }
        let kindName = ["roundedbox": "box", "cyl": "cylinder"][kind] ?? kind
        var mesh = shaped(kindName, s)
        let flip = stretch.map { $0 * sign } ?? sign
        if flip != SIMD3(repeating: 1) { mesh = mesh.transformed(Mat.scale(flip)) }
        // The old hemisphere was centred on its half height; keep that so existing scenes do not move.
        if kind == "hemisphere" { mesh = mesh.transformed(Mat.translation(SIMD3(0, -0.25 * size.y * sign.y, 0))) }
        return mesh
    }

    // MARK: Parametric parts

    static func shaped(_ kind: String, _ shape: StageShape) -> MeshData {
        var s = shape
        var warnings: [String] = []
        let finiteFields: [(String, WritableKeyPath<StageShape, Float?>)] = [
            ("taper", \.taper), ("bend", \.bend), ("twist", \.twist),
            ("w", \.w), ("h", \.h), ("depth", \.d), ("r", \.r), ("top", \.top), ("inner", \.inner),
            ("tube", \.tube), ("wire", \.wire), ("tooth", \.tooth), ("hole", \.hole), ("bevel", \.bevel),
            ("head", \.head), ("headR", \.headR), ("arc", \.arc), ("coils", \.coils), ("cut", \.cut), ("cutAt", \.cutAt)
        ]
        for (name, path) in finiteFields where s[keyPath: path]?.isFinite == false {
            warnings.append("ignored non-finite \(name)")
            s[keyPath: path] = nil
        }
        defer {
            for warning in warnings {
                FileHandle.standardError.write(Data("geometry: \(kind): \(warning)\n".utf8))
            }
        }
        let seg = min(max(s.seg ?? 96, 3), 160)   // 96 around: round parts read as round at full-screen size, no facets on the silhouette
        var mesh: MeshData
        let cut = s.cut.flatMap { $0 > 0 ? min($0, 340) : nil }
        let revolveStart: Float = cut.map { ((s.cutAt ?? 0) + $0 / 2) * .pi / 180 } ?? ((s.cutAt ?? 0) * .pi / 180)
        let sweep: Float = cut.map { (360 - $0) * .pi / 180 } ?? (s.arc.map { min(max($0, 1), 360) * .pi / 180 } ?? 2 * .pi)
        var legacyThickness = false
        switch kind {
        case "box", "roundedbox", "rbox":
            let size: SIMD3<Float>
            if let v = s.size, v.count >= 3, v.prefix(3).allSatisfy(\.isFinite) {
                size = SIMD3(v[0], v[1], v[2])
            } else {
                if s.size != nil { warnings.append("size needs three finite dimensions; used w, h and d") }
                size = SIMD3(s.w ?? 1, s.h ?? 1, s.d ?? 1)
            }
            let sides = simd_max(simd_abs(size), SIMD3(repeating: 1e-4))
            mesh = box(sides, radius: max(s.bevel ?? 0, 0.04 * min(sides.x, sides.y, sides.z)))   // no sharp corners: at least 4% of the smallest side
        case "cyl", "cylinder", "cone", "frustum", "tube":
            let r = max(s.r ?? 0.5, 1e-4)
            let top: Float = kind == "cone" ? 0 : (kind == "frustum" ? (s.top ?? r * 0.5) : (s.top ?? r))
            let hollow = kind == "tube"
            mesh = cylinder(r: r, top: max(top, 0), h: max(s.h ?? 1, 1e-4), inner: hollow ? min(s.inner ?? r * 0.8, r * 0.98) : nil,
                            bevel: max(s.bevel ?? 0, 0.04 * min(r, s.h ?? 1)), seg: seg, start: revolveStart, sweep: sweep, open: s.open == true)
            if !hollow && s.open != true {
                // The pole's coincident vertices can pass the area test through rounding.
                MeshValidation.removeCoincidentTriangles(&mesh)
            }
        case "blob":
            let built = GeometryBlob.build(s)
            mesh = built.0
            warnings += built.1
        case "sphere", "hemisphere":
            let dome = kind == "hemisphere" || s.dome == true
            mesh = sphere(r: max(s.r ?? 0.5, 1e-4), dome: dome, seg: kind == "hemisphere" ? min(seg, 64) : seg, start: revolveStart, sweep: sweep)
        case "capsule":
            mesh = capsule(r: max(s.r ?? 0.3, 1e-4), length: max(s.h ?? 1, 0), seg: seg, start: revolveStart, sweep: sweep)
        case "torus", "ring", "glowring":
            let big = max(s.r ?? 1, 1e-4)
            mesh = torus(r: big, tube: max(s.tube ?? min(0.2, 0.4 * big), 1e-4), arc: (s.arc ?? 360) * .pi / 180, seg: max(seg, 24) * 3 / 2)
        case "gear":
            mesh = gear(teeth: min(max(s.teeth ?? 16, 6), 200), r: max(s.r ?? 1, 1e-4), tooth: s.tooth, width: max(s.w ?? 0.3, 1e-4), hole: s.hole ?? 0)
        case "spring":
            let wire = max(s.wire ?? 0.06, 1e-4)
            mesh = MeshFactory.spring(turns: min(max(s.coils ?? 8, 0.5), 60), coil: max(s.r ?? 0.5, wire), wire: wire,
                                      height: max(s.h ?? 2, 2 * wire + 1e-3), stepsPerTurn: 48, sides: 20)
        case "lathe":
            var profile = s
            profile.thick = nil
            let usable = (s.profile ?? []).filter { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite }
            if usable.count < 2 { warnings.append("lathe needs at least two usable profile points; used a cylinder") }
            mesh = lathe(profile, seg: seg, start: revolveStart, sweep: sweep, cut: cut != nil)
            // The existing profile miter preserves revolved shell geometry, including poles and angular cuts.
            if s.clip == nil, let t = s.thick, t > 1e-5, t < (mesh.bounds.high - mesh.bounds.low).min() / 2,
               let first = usable.first, let last = usable.last, usable.count >= 2,
               !(usable.count > 2 && simd_distance(SIMD2(first[0], first[1]), SIMD2(last[0], last[1])) < 1e-6) {
                mesh = lathe(s, seg: seg, start: revolveStart, sweep: sweep, cut: cut != nil)
                legacyThickness = true
            }
        case "ovoid", "blade", "cushion":
            mesh = loft(s.roundedSections(kind), poles: (SIMD3(0, -1, 0), SIMD3(0, 1, 0)))
        case "loft":
            if let sections = s.loftSections {
                mesh = loft(sections)
            } else {
                warnings.append("loft needs at least two finite, equal-size sections; used a box")
                mesh = box(SIMD3(repeating: 1), radius: 0.04)
            }
        case "extrude", "prism":
            let valid = (s.points ?? []).filter { $0.count >= 2 && $0.prefix(2).allSatisfy(\.isFinite) }
            if valid.count < 3 || valid.count != s.points?.count {
                warnings.append("extrude needs a finite outline with at least three points")
            }
            mesh = extrude(outline: s.points ?? [], depth: max(s.d ?? s.h ?? 0.3, 1e-3), bevel: s.bevel ?? 0)
        case "pipe", "arrow", "sweep":
            mesh = path(kind, s)
        default:
            if ["wedge", "piston", "valve", "vase"].contains(kind), let fixed = MeshFactory.make(kind) {
                mesh = fixed
            } else {
                // Unknown kinds are a plain box, never a failure.
                mesh = box(SIMD3(s.w ?? 1, s.h ?? 1, s.d ?? 1), radius: s.bevel ?? 0.04)
            }
        }
        if mesh.indices.isEmpty || mesh.vertices.contains(where: { !$0.isFinite }) {
            warnings.append("base geometry is empty or non-finite; used a small box")
            mesh = box(SIMD3(repeating: 0.3), radius: 0)
        }
        let base = mesh
        var plane: GeometryClip.Plane?
        // Map the requested angle to a chord on non-revolved forms.
        if let cut, s.clip == nil, ["loft", "blob", "cushion", "ovoid", "blade", "sweep"].contains(kind) {
            let angle = (s.cutAt ?? 90) * .pi / 180
            let normal = SIMD3(cos(angle), 0, sin(angle))
            let reach = simd_dot(simd_abs(normal), mesh.bounds.high - mesh.bounds.low) / 2
            s.clip = [normal.x, 0, normal.z, cut == 180 ? 0 : reach * cos(cut * .pi / 360)]
        }
        if let values = s.clip {
            if let cut = GeometryClip.Plane(values) {
                let clipped = GeometryClip.apply(base, cut)
                mesh = clipped.0
                warnings += clipped.1
                if clipped.1.isEmpty { plane = cut }
            } else {
                warnings.append("clip needs four finite values and a nonzero normal; ignored")
            }
        }
        if let thickness = s.thick, !legacyThickness {
            let shell = GeometryShell.apply(base, clipped: mesh, plane: plane, thickness: thickness, cutFacing: s.cutFacing == true)
            mesh = shell.0
            warnings += shell.1
        }
        #if DEBUG
        let report = MeshValidation.check(mesh)
        if report.hasInvalidFaces || report.openEdges > 0 || report.inconsistentWinding > 0 || report.nonManifoldEdges > 0 {
            warnings.append("mesh check: \(report.nonFiniteValues) non-finite, \(report.degenerateTriangles) degenerate, "
                            + "\(report.openEdges) open edges, \(report.inconsistentWinding) winding conflicts, "
                            + "\(report.nonManifoldEdges) non-manifold edges, \(report.invalidIndices) invalid indices")
        }
        #endif
        // Axis: the part's long axis (+y) turned to the requested direction.
        if let a = s.axis, a.count >= 3, a.allSatisfy(\.isFinite) {
            let d = SIMD3(a[0], a[1], a[2])
            if simd_length(d) > 1e-6, abs(simd_normalize(d).y - 1) > 1e-5 {
                mesh = mesh.transformed(float4x4(simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(d))))
            }
        }
        if let a = s.around, a.n > 1 { mesh = around(mesh, a) }
        if let c = s.copies, c.n > 1, c.step.count >= 3 { mesh = copies(mesh, n: c.n, step: SIMD3(c.step[0], c.step[1], c.step[2])) }
        if let st = s.stretch, st.count >= 3, st.allSatisfy({ $0.isFinite && abs($0) > 1e-4 }), SIMD3(st[0], st[1], st[2]) != SIMD3(repeating: 1) {
            mesh = mesh.transformed(Mat.scale(SIMD3(st[0], st[1], st[2])))
        }
        return mesh
    }

    /// Round the outline first, then roll its edges into the caps. Share each ring so highlights cross the joins.
    static func extrude(outline raw: [[Float]], depth: Float, bevel: Float = 0, steps: Int = 6) -> MeshData {
        var pts: [SIMD2<Float>] = []
        for row in raw where row.count >= 2 && row[0].isFinite && row[1].isFinite {
            let p = SIMD2(row[0], row[1])
            if pts.last != p { pts.append(p) }
        }
        if pts.count > 1, pts.first == pts.last { pts.removeLast() }
        if pts.count < 3 { pts = [SIMD2(-0.5, -0.5), SIMD2(0.5, -0.5), SIMD2(0.5, 0.5), SIMD2(-0.5, 0.5)] }
        let low = pts.reduce(pts[0], simd_min), high = pts.reduce(pts[0], simd_max)
        let corner = max(bevel, 0.05 * min(high.x - low.x, high.y - low.y))
        pts = fillet(pts, corners: Set(pts.indices), radius: corner, closed: true, steps: steps)
        return plate(pts, depth: depth, bevel: min(0.5 * corner, 0.1 * depth))
    }

    private static func plate(_ outline: [SIMD2<Float>], depth: Float, bevel: Float, bore: Float? = nil) -> MeshData {
        var mesh = MeshData()
        let count = outline.count
        let edges = outline.indices.map { outline[($0 + 1) % count] - outline[$0] }
        let area = outline.indices.reduce(Float.zero) { $0 + outline[$1].x * edges[$1].y - outline[$1].y * edges[$1].x }
        let sign: Float = area < 0 ? -1 : 1
        let normals = edges.map { sign * SIMD2($0.y, -$0.x) / max(simd_length($0), 1e-10) }
        var inset: [SIMD2<Float>] = []
        let h = depth / 2
        for i in outline.indices {
            let prev = (i + count - 1) % count
            let sum = normals[prev] + normals[i]
            let n = simd_length(sum) > 1e-6 ? simd_normalize(sum) : SIMD2(1, 0)
            let p = outline[i]
            let b = min(bevel, 0.8 * min(simd_length(edges[prev]), simd_length(edges[i])))
            let q = p - n * b
            inset.append(q)
            _ = mesh.add(SIMD3(q, -h), SIMD3(0, 0, -1))
            _ = mesh.add(SIMD3(p, -h + b), SIMD3(n, 0))
            _ = mesh.add(SIMD3(p, h - b), SIMD3(n, 0))
            _ = mesh.add(SIMD3(q, h), SIMD3(0, 0, 1))
        }
        for i in outline.indices {
            for k in 0..<3 {
                let a = UInt32(4 * i + k), b = UInt32(4 * ((i + 1) % count) + k)
                MeshFactory.triangle(&mesh, a, b, a + 1)
                MeshFactory.triangle(&mesh, a + 1, b, b + 1)
            }
        }
        if bore == 0 {
            for k in [0, 3] {
                let sign: Float = k == 0 ? -1 : 1
                let hub = mesh.add(SIMD3(0, 0, sign * h), SIMD3(0, 0, sign))
                for i in outline.indices {
                    MeshFactory.triangle(&mesh, hub, UInt32(4 * i + k), UInt32(4 * ((i + 1) % count) + k))
                }
            }
        } else if let bore {
            // A gear is star-shaped. Connect each tooth to the corresponding angle on the axle.
            let start = UInt32(mesh.vertexCount)
            for p in inset {
                let n = simd_normalize(p)
                for z in [-h, h] {
                    _ = mesh.add(SIMD3(n * bore, z), SIMD3(0, 0, z.sign == .minus ? -1 : 1))
                    _ = mesh.add(SIMD3(n * bore, z), SIMD3(-n, 0))
                }
            }
            for i in outline.indices {
                let a = UInt32(4 * i), b = UInt32(4 * ((i + 1) % count))
                let c = start + a, d = start + b
                for (u, v, w, x) in [(a,b,c,d), (a+3,b+3,c+2,d+2), (c+1,d+1,c+3,d+3)] {
                    MeshFactory.triangle(&mesh, u, v, w)
                    MeshFactory.triangle(&mesh, w, v, x)
                }
            }
        } else {
            for (a, b, c) in earClip(inset) {
                for k in [0, 3] {
                    MeshFactory.triangle(&mesh, UInt32(4*a+k), UInt32(4*b+k), UInt32(4*c+k))
                }
            }
        }
        return mesh
    }

    static func loft(_ sections: [[SIMD3<Float>]], poles: (SIMD3<Float>, SIMD3<Float>)? = nil) -> MeshData {
        var mesh = MeshData()
        let count = sections[0].count
        let first = sections[0]
        var area: Float = 0
        for j in first.indices {
            let next = first[(j + 1) % count]
            area += first[j].x * next.z - first[j].z * next.x
        }
        let orientation: Float = area >= 0 ? 1 : -1
        for i in sections.indices {
            for j in 0..<count {
                if let poles, i == 0 || i == sections.count - 1 {
                    _ = mesh.add(sections[i][j], i == 0 ? poles.0 : poles.1)
                    continue
                }
                let along = sections[min(i + 1, sections.count - 1)][j] - sections[max(i - 1, 0)][j]
                let across = sections[i][(j + 1) % count] - sections[i][(j + count - 1) % count]
                let normal = orientation * simd_cross(along, across)
                let length = simd_length(normal)
                _ = mesh.add(sections[i][j], length > 1e-12 ? normal / length : SIMD3(1, 0, 0))
            }
        }
        for i in 0..<(sections.count - 1) {
            for j in 0..<count {
                let a = UInt32(i * count + j), b = UInt32(i * count + (j + 1) % count)
                let c = a + UInt32(count), d = b + UInt32(count)
                if orientation > 0 {
                    MeshFactory.triangle(&mesh, a, c, b)
                    MeshFactory.triangle(&mesh, b, c, d)
                } else {
                    MeshFactory.triangle(&mesh, a, b, c)
                    MeshFactory.triangle(&mesh, b, d, c)
                }
            }
        }
        if poles != nil { return mesh }
        for (ring, direction) in [(first, Float(-1)), (sections[sections.count - 1], 1)] {
            let normal = SIMD3<Float>(0, direction, 0)
            let indices = ring.map { mesh.add($0, normal) }
            // Tiny tips lose the sliver triangles from ear clipping. Fan only if the centre sees every edge.
            let centre = ring.reduce(.zero, +) / Float(count)
            if ring.indices.allSatisfy({ i in
                let a = ring[i] - centre, b = ring[(i + 1) % count] - centre
                return orientation * (a.x * b.z - a.z * b.x) > 1e-7
            }) {
                let hub = mesh.add(centre, normal)
                for i in ring.indices { MeshFactory.triangle(&mesh, hub, indices[i], indices[(i + 1) % count]) }
                continue
            }
            for (a, b, c) in earClip(ring.map({ SIMD2($0.x, $0.z) })) {
                if direction > 0 { MeshFactory.triangle(&mesh, indices[a], indices[c], indices[b]) }
                else { MeshFactory.triangle(&mesh, indices[a], indices[b], indices[c]) }
            }
        }
        return mesh
    }

    // MARK: Copies

    static func around(_ base: MeshData, _ a: StageAround) -> MeshData {
        var axis = SIMD3<Float>(0, 1, 0)
        if let v = a.axis, v.count >= 3, simd_length(SIMD3(v[0], v[1], v[2])) > 1e-6 { axis = simd_normalize(SIMD3(v[0], v[1], v[2])) }
        let offset = (a.offset.flatMap { $0.count >= 3 ? SIMD3($0[0], $0[1], $0[2]) : nil }) ?? .zero
        var blade = base
        if let twist = a.twist, twist != 0 {
            // Pitch each copy about its own radial direction (the offset direction, or a direction across the axis).
            var radial = simd_length(offset) > 1e-6 ? simd_normalize(offset) : simd_cross(axis, SIMD3(0, 0, 1))
            if simd_length(radial) < 1e-6 { radial = SIMD3(1, 0, 0) }
            blade = blade.transformed(float4x4(simd_quatf(angle: twist * .pi / 180, axis: simd_normalize(radial))))
        }
        blade = blade.transformed(Mat.translation(offset))
        let n = min(max(a.n, 1), 256)
        let count = max(1, min(n, maxTotalVertices / max(blade.vertexCount, 1)))
        var out = MeshData()
        for k in 0..<count {
            out.append(blade.transformed(float4x4(simd_quatf(angle: 2 * .pi * Float(k) / Float(count), axis: axis))))
        }
        out.batches = count
        return out
    }

    static func copies(_ base: MeshData, n: Int, step: SIMD3<Float>) -> MeshData {
        let count = max(1, min(min(n, 256), maxTotalVertices / max(base.vertexCount, 1)))
        var out = MeshData()
        for k in 0..<count { out.append(base.transformed(Mat.translation(step * Float(k)))) }
        out.batches = count
        return out
    }

    // MARK: Box

    /// A box of exactly `size`, edges rounded with a true quarter circle of `radius` (capped at 0.45 of the smallest side).
    static func box(_ size: SIMD3<Float>, radius: Float) -> MeshData {
        var m = MeshData()
        let h = size / 2
        let r = min(max(radius, 0), 0.45 * min(size.x, size.y, size.z))
        if r <= 0.0005 {
            for axis in 0..<3 {
                for sign in [Float(-1), 1] {
                    let u = (axis + 1) % 3, v = (axis + 2) % 3
                    var normal = SIMD3<Float>.zero
                    normal[axis] = sign
                    var ids: [UInt32] = []
                    for (a, b) in [(Float(-1), Float(-1)), (1, -1), (1, 1), (-1, 1)] {
                        var p = SIMD3<Float>.zero
                        p[axis] = sign * h[axis]; p[u] = a * h[u]; p[v] = b * h[v]
                        ids.append(m.add(p, normal))
                    }
                    MeshFactory.triangle(&m, ids[0], ids[1], ids[2])
                    MeshFactory.triangle(&m, ids[0], ids[2], ids[3])
                }
            }
            return m
        }
        let inner = h - SIMD3(repeating: r)
        let half = 5   // 10 segments round each corner
        func line(_ extent: Float) -> [Float] {
            var positive: [Float] = (0...half).map { extent - r + r * tan(Float($0) * (Float.pi / 4) / Float(half)) }
            positive[half] = extent
            return positive.reversed().map { -$0 } + positive
        }
        for axis in 0..<3 {
            for sign in [Float(-1), 1] {
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                let lu = line(h[u]), lv = line(h[v])
                let base = UInt32(m.vertexCount)
                for j in lv.indices {
                    for i in lu.indices {
                        var q = SIMD3<Float>.zero
                        q[axis] = sign * h[axis]; q[u] = lu[i]; q[v] = lv[j]
                        let c = simd_clamp(q, -inner, inner)
                        let n = simd_normalize(q - c)
                        _ = m.add(c + n * r, n)
                    }
                }
                let w = UInt32(lu.count)
                for j in 0..<(lv.count - 1) {
                    for i in 0..<(lu.count - 1) {
                        let a = base + UInt32(j) * w + UInt32(i)
                        MeshFactory.triangle(&m, a, a + 1, a + w + 1)
                        MeshFactory.triangle(&m, a, a + w + 1, a + w)
                    }
                }
            }
        }
        return m
    }

    // MARK: Revolved parts

    /// Rounds the chosen corners of a profile with arcs (10 steps). `radius` is absolute, limited to 0.45 of the adjoining edges.
    static func fillet(_ pts: [SIMD2<Float>], corners: Set<Int>, radius: Float, closed: Bool, steps: Int = 10) -> [SIMD2<Float>] {
        guard radius > 1e-6 else { return pts }
        var out: [SIMD2<Float>] = []
        let n = pts.count
        for i in pts.indices {
            let p = pts[i]
            let hasNeighbours = closed || (i > 0 && i < n - 1)
            guard corners.contains(i), hasNeighbours else { out.append(p); continue }
            let before = p - pts[(i + n - 1) % n], after = pts[(i + 1) % n] - p
            let lb = simd_length(before), la = simd_length(after)
            guard lb > 1e-7, la > 1e-7 else { out.append(p); continue }
            let a = before / lb, b = after / la
            let cross = a.x * b.y - a.y * b.x
            let turn = acos(min(1, max(-1, simd_dot(a, b))))
            guard turn > 1e-3, turn < Float.pi - 1e-3 else { out.append(p); continue }
            let tangent = tan(turn / 2)
            let distance = min(radius * tangent, 0.45 * min(lb, la))
            let rr = distance / tangent
            // Outside of the turn, on the side the corner points to.
            let outside = cross >= 0 ? SIMD2(a.y, -a.x) : SIMD2(-a.y, a.x)
            let centre = p - a * distance - outside * rr
            for step in 0...steps {
                let theta = turn * Float(step) / Float(steps)
                out.append(centre + rr * (outside * cos(theta) + a * sin(theta)))
            }
        }
        return out
    }

    static func cylinder(r: Float, top: Float, h: Float, inner: Float?, bevel: Float, seg: Int, start: Float, sweep: Float, open: Bool) -> MeshData {
        let hh = h / 2
        let limit = 0.45 * min(r, top > 1e-6 ? top : r, h)
        let b = min(max(bevel, 0), limit)
        if let inner {
            let wall = (r - inner)
            let rim = min(b, 0.45 * wall, 0.45 * h)
            let pts: [SIMD2<Float>] = [SIMD2(r, -hh), SIMD2(top, hh), SIMD2(inner, hh), SIMD2(inner, -hh)]
            let rounded = fillet(pts, corners: [0, 1, 2, 3], radius: rim, closed: true)
            return revolve(rounded, closed: true, seg: seg, start: start, sweep: sweep, capped: true)
        }
        if open {
            return revolve([SIMD2(r, -hh), SIMD2(top, hh)], closed: false, seg: seg, start: start, sweep: sweep, capped: false)
        }
        var pts: [SIMD2<Float>] = [SIMD2(0, -hh), SIMD2(r, -hh)]
        var corners: Set<Int> = [1]
        if top > 1e-6 {
            pts.append(SIMD2(top, hh)); corners.insert(2)
        } else if b > 0 {
            // Stop the flank just below the pole so the pole normal only rounds the tip.
            let drop = min(b, 0.05 * h)
            pts.append(SIMD2(r * drop / h, hh - drop))
        }
        pts.append(SIMD2(0, hh))
        return revolve(fillet(pts, corners: corners, radius: b, closed: false), closed: false, seg: seg, start: start, sweep: sweep, capped: true)
    }

    static func sphere(r: Float, dome: Bool, seg: Int, start: Float, sweep: Float) -> MeshData {
        let rings = max(8, seg * 2 / 3)
        var pts: [SIMD2<Float>] = []
        let from: Float = dome ? 0 : -Float.pi / 2
        let count = dome ? rings / 2 : rings
        if dome { pts.append(SIMD2(0, 0)) }
        for k in 0...count {
            let a = from + (dome ? Float.pi / 2 : Float.pi) * Float(k) / Float(count)
            pts.append(SIMD2(max(0, r * cos(a)), r * sin(a)))
        }
        if dome { pts = fillet(pts, corners: [1], radius: 0.03 * r, closed: false, steps: 4) }
        return revolve(pts, closed: false, seg: seg, start: start, sweep: sweep, capped: true)
    }

    static func capsule(r: Float, length: Float, seg: Int, start: Float, sweep: Float) -> MeshData {
        var pts: [SIMD2<Float>] = []
        let arc = 18
        for k in 0...arc {
            let a = -Float.pi / 2 + (Float.pi / 2) * Float(k) / Float(arc)
            pts.append(SIMD2(max(0, r * cos(a)), -length / 2 + r * sin(a)))
        }
        for k in 0...arc {
            let a = (Float.pi / 2) * Float(k) / Float(arc)
            pts.append(SIMD2(max(0, r * cos(a)), length / 2 + r * sin(a)))
        }
        return revolve(pts, closed: false, seg: seg, start: start, sweep: sweep, capped: true)
    }

    /// A revolved 2D outline. With `thick`, an open outline becomes a shell, thickened toward the axis.
    static func lathe(_ s: StageShape, seg: Int, start: Float, sweep: Float, cut: Bool) -> MeshData {
        var pts = (s.profile ?? []).filter { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite }.prefix(400).map { SIMD2(max($0[0], 0), $0[1]) }
        guard pts.count >= 2 else { return cylinder(r: 0.5, top: 0.5, h: 1, inner: nil, bevel: 0.03, seg: seg, start: start, sweep: sweep, open: false) }
        var closed = simd_distance(pts[0], pts[pts.count - 1]) < 1e-6 && pts.count > 2
        if closed { pts.removeLast() }
        pts = smoothProfile(pts, closed: closed)
        if let t = s.thick, t > 1e-5, !closed {
            // Offset every point along its averaged normal toward the axis, then close the loop.
            var inward = SIMD2<Float>(0, 0)
            var normals: [SIMD2<Float>] = []
            var segmentNormals: [SIMD2<Float>] = []
            for i in 0..<(pts.count - 1) {
                let d = pts[i + 1] - pts[i]
                let l = simd_length(d)
                let n = l > 1e-9 ? SIMD2(d.y, -d.x) / l : SIMD2<Float>(0, 0)
                segmentNormals.append(n)
                inward += n * l
            }
            // Pick the side that faces the axis on balance (when the outline is vertical this is simply smaller radius).
            let towardAxis: Float = inward.x > 0 ? -1 : 1
            for i in pts.indices {
                var n = SIMD2<Float>(0, 0)
                if i > 0 { n += segmentNormals[i - 1] }
                if i < segmentNormals.count { n += segmentNormals[i] }
                let l = simd_length(n)
                normals.append(l > 1e-6 ? n / l : SIMD2(0, 0))
            }
            var innerPts: [SIMD2<Float>] = []
            for i in pts.indices {
                let n = normals[i]
                // Mitre: scale by 1/cos of half the corner so the wall keeps its thickness around bends.
                let own = i < segmentNormals.count ? segmentNormals[i] : segmentNormals[i - 1]
                let c = max(simd_dot(n, own), 0.5)
                var q = pts[i] + n * (towardAxis * t / c)
                q.x = max(q.x, 0)
                innerPts.append(q)
            }
            pts = pts + innerPts.reversed()
            closed = true
        }
        let corners = pts.indices.filter { i in
            guard pts[i].x > 1e-5, closed || (i > 0 && i + 1 < pts.count) else { return false }
            let a = pts[i] - pts[(i + pts.count - 1) % pts.count], b = pts[(i + 1) % pts.count] - pts[i]
            return simd_dot(a, b) < 0.75 * simd_length(a) * simd_length(b)
        }
        let radius = max(s.bevel ?? 0, (pts.map { $0.x }.max() ?? 0) * 0.015)
        pts = fillet(pts, corners: Set(corners), radius: radius, closed: closed, steps: 5)
        return revolve(Array(pts), closed: closed, seg: seg, start: start, sweep: sweep, capped: cut)
    }

    /// A model writes a curved profile as a handful of points; joined straight, a bottle or teapot shows kinks. Runs between sharp
    /// corners (a turn of more than 50 degrees, such as a rim or the edge of a base) become a Catmull-Rom curve through the same
    /// points; the corners themselves stay sharp. Points on the axis stay on it.
    static func smoothProfile(_ pts: [SIMD2<Float>], closed: Bool, steps: Int = 8) -> [SIMD2<Float>] {
        let n = pts.count
        guard n >= 3 else { return pts }
        func at(_ i: Int) -> SIMD2<Float> { closed ? pts[(i % n + n) % n] : pts[min(max(i, 0), n - 1)] }
        func sharp(_ i: Int) -> Bool {
            guard closed || (i > 0 && i < n - 1) else { return true }
            let a = simd_normalize(at(i) - at(i - 1)), b = simd_normalize(at(i + 1) - at(i))
            return !(a.x.isFinite && b.x.isFinite) || simd_dot(a, b) < cos(50 * Float.pi / 180)
        }
        var out: [SIMD2<Float>] = []
        for i in 0..<(closed ? n : n - 1) {
            let p1 = at(i), p2 = at(i + 1)
            // At a sharp corner the curve does not look past it: the neighbour is mirrored, so the side stays straight into the corner.
            let p0 = sharp(i) ? 2 * p1 - p2 : at(i - 1)
            let p3 = sharp(i + 1) ? 2 * p2 - p1 : at(i + 2)
            out.append(p1)
            for k in 1..<steps {
                let t = Float(k) / Float(steps), t2 = t * t, t3 = t2 * t
                let c1: SIMD2<Float> = p2 - p0
                let c2: SIMD2<Float> = 2 * p0 - 5 * p1 + 4 * p2 - p3
                let c3: SIMD2<Float> = 3 * p1 - p0 - 3 * p2 + p3
                var q: SIMD2<Float> = 0.5 * (2 * p1 + c1 * t + c2 * t2 + c3 * t3)
                q.x = max(q.x, 0)
                if p1.x == 0 && p2.x == 0 { q.x = 0 }
                out.append(q)
            }
        }
        if !closed { out.append(pts[n - 1]) }
        return out
    }

    /// Core of every revolved part: revolves `pts` (radius, y) about y over `sweep` radians starting at angle `start`. Hard corners
    /// (over about 40 degrees) keep their own normals, soft ones are smoothed; a partial revolve gets flat cut faces when `capped`.
    static func revolve(_ input: [SIMD2<Float>], closed: Bool, seg: Int, start: Float, sweep: Float, capped: Bool) -> MeshData {
        var pts: [SIMD2<Float>] = []
        for p in input where pts.last.map({ simd_distance($0, p) > 1e-7 }) ?? true { pts.append(p) }
        if closed, let first = pts.first, pts.count > 2, simd_distance(first, pts[pts.count - 1]) < 1e-7 { pts.removeLast() }
        guard pts.count >= 2 else { return MeshData() }
        // Orientation: for a closed or axis-to-axis outline, flip so normals point away from the enclosed area.
        let touchesAxis = !closed && pts[0].x < 1e-6 && pts[pts.count - 1].x < 1e-6
        var area: Float = 0
        for i in pts.indices { let a = pts[i], b = pts[(i + 1) % pts.count]; area += a.x * b.y - b.x * a.y }
        let flip: Float = (closed || touchesAxis) && area < 0 ? -1 : 1
        let loop = closed ? pts + [pts[0]] : pts
        var segments: [(a: SIMD2<Float>, b: SIMD2<Float>, n: SIMD2<Float>)] = []
        for i in 0..<(loop.count - 1) {
            let d = loop[i + 1] - loop[i]
            let l = simd_length(d)
            guard l > 1e-9 else { continue }
            segments.append((loop[i], loop[i + 1], flip * SIMD2(d.y, -d.x) / l))
        }
        guard !segments.isEmpty else { return MeshData() }
        let full = sweep >= 2 * .pi - 1e-4
        let steps = max(3, Int((Float(seg) * (full ? 1 : sweep / (2 * .pi))).rounded()))
        let angleStep = full ? 2 * .pi / Float(steps) : sweep / Float(steps)
        var m = MeshData()
        let soft: Float = 0.766          // cos 40 degrees
        let count = segments.count
        var previousNormal: SIMD2<Float>?
        for (i, sgm) in segments.enumerated() {
            let prev: Int? = i > 0 ? i - 1 : (closed ? count - 1 : nil)
            let next: Int? = i < count - 1 ? i + 1 : (closed ? 0 : nil)
            func blend(_ other: Int?) -> SIMD2<Float> {
                guard let other, simd_dot(segments[other].n, sgm.n) > soft else { return sgm.n }
                let sum = sgm.n + segments[other].n
                return simd_length(sum) > 1e-6 ? simd_normalize(sum) : sgm.n
            }
            func pole(_ n: SIMD2<Float>, _ p: SIMD2<Float>) -> SIMD2<Float> { p.x < 1e-6 ? SIMD2(0, n.y >= 0 ? 1 : -1) : n }
            let n0 = pole(blend(prev), sgm.a), n1 = pole(blend(next), sgm.b)
            if sgm.a.x < 1e-6 && sgm.b.x < 1e-6 { previousNormal = nil; continue }
            let shared = previousNormal == n0
            let base = UInt32(m.vertexCount - (shared ? steps + 1 : 0))
            previousNormal = n1
            for (p, n) in [(sgm.a, n0), (sgm.b, n1)].dropFirst(shared ? 1 : 0) {
                for s in 0...steps {
                    let t = start + angleStep * Float(s)
                    let c = cos(t), sn = sin(t)
                    _ = m.add(SIMD3(c * p.x, p.y, sn * p.x), SIMD3(c * n.x, n.y, sn * n.x))
                }
            }
            let stride = UInt32(steps + 1)
            for s in 0..<steps {
                let a = base + UInt32(s), c = a + stride
                MeshFactory.triangle(&m, a, a + 1, c + 1)
                MeshFactory.triangle(&m, a, c + 1, c)
            }
        }
        if !full && capped && (closed || touchesAxis) {
            let polygon = pts
            for (angle, side) in [(start, Float(-1)), (start + sweep, Float(1))] {
                let c = cos(angle), sn = sin(angle)
                let normal = side * SIMD3<Float>(-sn, 0, c)
                let ids = polygon.map { m.add(SIMD3(c * $0.x, $0.y, sn * $0.x), normal) }
                for t in earClip(polygon) { MeshFactory.triangle(&m, ids[t.0], ids[t.1], ids[t.2]) }
            }
        }
        return m
    }

    /// Triangulates a simple polygon (any winding) by ear clipping.
    static func earClip(_ poly: [SIMD2<Float>]) -> [(Int, Int, Int)] {
        var idx = Array(poly.indices)
        var area: Float = 0
        for i in poly.indices { let a = poly[i], b = poly[(i + 1) % poly.count]; area += a.x * b.y - b.x * a.y }
        if area < 0 { idx.reverse() }
        func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        func inside(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Bool {
            cross(a, b, p) >= -1e-9 && cross(b, c, p) >= -1e-9 && cross(c, a, p) >= -1e-9
        }
        var out: [(Int, Int, Int)] = []
        var guardCount = 0
        while idx.count > 3 && guardCount < 10_000 {
            guardCount += 1
            var clipped = false
            for k in idx.indices {
                let i0 = idx[(k + idx.count - 1) % idx.count], i1 = idx[k], i2 = idx[(k + 1) % idx.count]
                let a = poly[i0], b = poly[i1], c = poly[i2]
                guard cross(a, b, c) > 1e-12 else { continue }
                if idx.contains(where: { $0 != i0 && $0 != i1 && $0 != i2 && inside(poly[$0], a, b, c) && poly[$0] != a && poly[$0] != b && poly[$0] != c }) { continue }
                out.append((i0, i1, i2))
                idx.remove(at: k)
                clipped = true
                break
            }
            if !clipped { idx.remove(at: 0) }      // degenerate leftovers: drop a vertex rather than loop forever
        }
        if idx.count == 3 { out.append((idx[0], idx[1], idx[2])) }
        return out
    }

    // MARK: Torus, gear

    static func torus(r: Float, tube: Float, arc: Float, seg: Int) -> MeshData {
        var m = MeshData()
        let sides = 32
        let sweep = min(max(arc, 0.01), 2 * .pi)
        let full = sweep >= 2 * .pi - 1e-4
        let steps = max(3, Int((Float(seg) * (full ? 1 : sweep / (2 * .pi))).rounded()))
        for i in 0...steps {
            let u = sweep * Float(i) / Float(steps)
            let centre = SIMD3<Float>(cos(u) * r, 0, sin(u) * r)
            for j in 0...sides {
                let v = 2 * Float.pi * Float(j) / Float(sides)
                let dir = SIMD3<Float>(cos(u) * cos(v), sin(v), sin(u) * cos(v))
                _ = m.add(centre + dir * tube, dir)
            }
        }
        let stride = UInt32(sides + 1)
        for i in 0..<steps {
            for j in 0..<sides {
                let a = UInt32(i) * stride + UInt32(j), b = a + stride
                MeshFactory.triangle(&m, a, b, a + 1)
                MeshFactory.triangle(&m, a + 1, b, b + 1)
            }
        }
        if !full {
            for (u, side) in [(Float(0), Float(-1)), (sweep, Float(1))] {
                let centre = SIMD3<Float>(cos(u) * r, 0, sin(u) * r)
                let normal = side * SIMD3<Float>(-sin(u), 0, cos(u))
                let hub = m.add(centre, normal)
                let ring = (0...sides).map { j -> UInt32 in
                    let v = 2 * Float.pi * Float(j) / Float(sides)
                    return m.add(centre + SIMD3(cos(u) * cos(v), sin(v), sin(u) * cos(v)) * tube, normal)
                }
                for j in 0..<sides { MeshFactory.triangle(&m, hub, ring[j], ring[j + 1]) }
            }
        }
        return m
    }

    /// Spur gear, axle along y: `teeth` teeth of depth `tooth` (default 14 percent of r) out to radius `r`, width `width`, an axle hole.
    static func gear(teeth: Int, r: Float, tooth: Float?, width: Float, hole: Float) -> MeshData {
        let depth = min(max(tooth ?? 0.14 * r, 0.001), 0.6 * r)
        let root = r - depth
        let step = 2 * Float.pi / Float(teeth)
        var outline: [SIMD2<Float>] = []
        for i in 0..<teeth {
            for (f, radius) in [(Float(0), root), (0.2, r), (0.5, r), (0.7, root)] {
                let angle = step * (Float(i) + f)
                outline.append(SIMD2(cos(angle), sin(angle)) * radius)
            }
        }
        let corner = min(0.14 * depth, 0.06 * r * step)
        var rounded = fillet(outline, corners: Set(outline.indices), radius: corner, closed: true, steps: 4)
        let scale = r / (rounded.map { simd_length($0) }.max() ?? r)
        for i in rounded.indices { rounded[i] *= scale }
        let gear = plate(rounded, depth: width, bevel: min(corner * 0.5, width * 0.1),
                         bore: hole > 1e-4 ? min(hole, 0.8 * root) : 0)
        return gear.transformed(Mat.rotation(SIMD3(-Float.pi / 2, 0, 0)))
    }

    // MARK: Pipes and arrows

    /// Centripetal Catmull-Rom samples through `points`.
    static func curve(_ points: [SIMD3<Float>], perSegment: Int) -> [SIMD3<Float>] {
        guard points.count > 2 else { return points }
        func knot(_ t: Float, _ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { t + max(pow(simd_distance(a, b), 0.5), 1e-4) }
        var out: [SIMD3<Float>] = []
        for i in 0..<(points.count - 1) {
            let p1 = points[i], p2 = points[i + 1]
            let p0 = i > 0 ? points[i - 1] : p1 + (p1 - p2)
            let p3 = i + 2 < points.count ? points[i + 2] : p2 + (p2 - p1)
            let t0: Float = 0, t1 = knot(t0, p0, p1), t2 = knot(t1, p1, p2), t3 = knot(t2, p2, p3)
            for s in 0..<perSegment {
                let t = t1 + (t2 - t1) * Float(s) / Float(perSegment)
                let a1 = p0 * ((t1 - t) / (t1 - t0)) + p1 * ((t - t0) / (t1 - t0))
                let a2 = p1 * ((t2 - t) / (t2 - t1)) + p2 * ((t - t1) / (t2 - t1))
                let a3 = p2 * ((t3 - t) / (t3 - t2)) + p3 * ((t - t2) / (t3 - t2))
                let b1 = a1 * ((t2 - t) / (t2 - t0)) + a2 * ((t - t0) / (t2 - t0))
                let b2 = a2 * ((t3 - t) / (t3 - t1)) + a3 * ((t - t1) / (t3 - t1))
                out.append(b1 * ((t2 - t) / (t2 - t1)) + b2 * ((t - t1) / (t2 - t1)))
            }
        }
        out.append(points[points.count - 1])
        return out
    }

    static func tubeAlong(_ centres: [SIMD3<Float>], radius: Float, sides: Int, endRadius: Float? = nil) -> MeshData {
        var m = MeshData()
        var line: [SIMD3<Float>] = []
        for p in centres where line.last.map({ simd_distance($0, p) > 1e-6 }) ?? true { line.append(p) }
        guard line.count >= 2 else { return m }
        var tangents: [SIMD3<Float>] = []
        for i in line.indices {
            let a = line[max(i - 1, 0)], b = line[min(i + 1, line.count - 1)]
            let delta = b - a
            tangents.append(simd_length(delta) > 1e-6 ? simd_normalize(delta) : simd_normalize(b - line[i]))
        }
        // Parallel transport keeps the frame from twisting along the curve.
        var seed = abs(tangents[0].y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        var normals: [SIMD3<Float>] = []
        for t in tangents {
            var n = seed - simd_dot(seed, t) * t
            if simd_length(n) < 1e-5 {
                n = simd_cross(t, abs(t.z) < 0.9 ? SIMD3(0, 0, 1) : SIMD3(1, 0, 0))
            }
            n = simd_normalize(n)
            normals.append(n)
            seed = n
        }
        if let endRadius {
            let last = line.count - 1
            let circle = (0..<sides).map { j -> SIMD2<Float> in
                let a = 2 * Float.pi * Float(j) / Float(sides)
                return SIMD2(cos(a), sin(a))
            }
            var sections: [[SIMD3<Float>]] = []
            for i in -10...(last + 10) {
                let k = min(last, max(0, i))
                let angle = Float(i - k) * .pi / 20
                let u = Float(k) / Float(last)
                let r = radius + (endRadius - radius) * u * u * (3 - 2 * u)
                let center = line[k] + tangents[k] * (r * sin(angle))
                let x = normals[k], z = simd_cross(x, tangents[k])
                let width = abs(i - k) == 10 ? 0 : r * cos(angle)
                sections.append(circle.map { center + (x * $0.x + z * $0.y) * width })
            }
            return loft(sections, poles: (-tangents[0], tangents[last]))
        }
        MeshFactory.sweep(&m, centres: line, tangents: tangents, normals: normals, radius: radius, sides: sides)
        return m
    }

    static func path(_ kind: String, _ s: StageShape) -> MeshData {
        let pts = (s.points ?? []).filter { $0.count >= 3 && $0.allSatisfy(\.isFinite) }.prefix(200).map { SIMD3($0[0], $0[1], $0[2]) }
        if kind == "sweep" {
            let path = pts.count >= 2 ? pts : [SIMD3(0, -0.5, 0), SIMD3(0, 0.5, 0)]
            let r = max(s.r ?? 0.1, 1e-4)
            let samples = curve(path, perSegment: min(16, 800 / path.count))
            return tubeAlong(samples, radius: r, sides: 32, endRadius: max(s.top ?? r, 1e-4))
        }
        guard pts.count >= 2 else { return MeshFactory.pipe() }
        let perSegment = pts.count > 40 ? 6 : (pts.count > 12 ? 12 : 24)
        let centres = curve(Array(pts), perSegment: perSegment)
        if kind == "pipe" {
            return tubeAlong(centres, radius: max(s.r ?? 0.1, 1e-4), sides: min(max(s.seg ?? 28, 3), 64))
        }
        // Arrow: shaft along the curve, a cone head turned to the end tangent, a ball at the start.
        let r = max(s.r ?? 0.04, 1e-4)
        var lengths: [Float] = [0]
        for i in 1..<centres.count { lengths.append(lengths[i - 1] + simd_distance(centres[i], centres[i - 1])) }
        let total = lengths.last ?? 0
        let head = min(s.head ?? 5 * r, 0.6 * total)
        let headRadius = s.headR ?? 2.6 * r
        var shaft: [SIMD3<Float>] = []
        var cutPoint = centres[centres.count - 1]
        for i in centres.indices {
            if lengths[i] <= total - head { shaft.append(centres[i]) }
            else {
                let k = max(i - 1, 0)
                let span = max(lengths[i] - lengths[k], 1e-9)
                cutPoint = centres[k] + (centres[i] - centres[k]) * ((total - head - lengths[k]) / span)
                shaft.append(cutPoint)
                break
            }
        }
        var m = tubeAlong(shaft, radius: r, sides: 24)
        let direction = simd_normalize(centres[centres.count - 1] - cutPoint)
        let headProfile = fillet([SIMD2(0, 0), SIMD2(headRadius, 0), SIMD2(0, head)], corners: [1],
                                 radius: 0.05 * headRadius, closed: false, steps: 4)
        let cone = revolve(headProfile, closed: false, seg: 36, start: 0, sweep: 2 * .pi, capped: false)
        m.append(cone.transformed(Mat.translation(cutPoint) * float4x4(simd_quatf(from: SIMD3(0, 1, 0), to: direction))))
        m.append(sphere(r: r, dome: false, seg: 24, start: 0, sweep: 2 * .pi).transformed(Mat.translation(centres[0])))
        return m
    }
}

// MARK: - Probe (used by the generator self-tests)

/// Measurements of a built part, so tests outside this module can check size, normals and winding without touching meshes.
public struct StageMeshStats {
    public var vertexCount: Int
    public var triangleCount: Int
    public var low: SIMD3<Float>
    public var high: SIMD3<Float>
    public var uniform: Float
    public var minNormalLength: Float
    public var maxNormalLength: Float
    public var allFinite: Bool
    public var indicesInRange: Bool
    /// Positions and normals, for tests that need a closer look.
    public var positions: [SIMD3<Float>]
    public var normals: [SIMD3<Float>]
}

public enum StageMeshProbe {
    public static func stats(for part: StagePart) -> StageMeshStats {
        let built = StageGenerators.build(part)
        let m = built.mesh
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        for i in stride(from: 0, to: m.vertices.count, by: 6) {
            positions.append(SIMD3(m.vertices[i], m.vertices[i + 1], m.vertices[i + 2]))
            normals.append(SIMD3(m.vertices[i + 3], m.vertices[i + 4], m.vertices[i + 5]))
        }
        let lengths = normals.map { simd_length($0) }
        let b = m.bounds
        return StageMeshStats(vertexCount: m.vertexCount, triangleCount: m.indices.count / 3, low: b.low, high: b.high,
                              uniform: built.uniform, minNormalLength: lengths.min() ?? 0, maxNormalLength: lengths.max() ?? 0,
                              allFinite: m.vertices.allSatisfy(\.isFinite), indicesInRange: m.indices.allSatisfy { Int($0) < m.vertexCount },
                              positions: positions, normals: normals)
    }
}

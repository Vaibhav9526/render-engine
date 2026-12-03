import Foundation
import ORE
import simd

/// Mesh sanity for every part kind: buffer layout, index range, bounds and unit normals. No GPU needed.
func runShapeTests() -> Bool {
    var failures = 0
    func check(_ name: String, _ ok: Bool) {
        print(ok ? "PASS" : "FAIL", name)
        if !ok { failures += 1 }
    }

    let kinds = ["box", "sphere", "cylinder", "cone", "torus", "gear",
                 "roundedbox", "capsule", "hemisphere", "frustum", "spring", "pipe", "piston", "valve", "vase"]
    for kind in kinds {
        let mesh = MeshFactory.make(kind)
        let vertexCount = mesh.vertices.count / 6
        check("\(kind) has vertices and indices",
              !mesh.vertices.isEmpty && !mesh.indices.isEmpty
              && mesh.vertices.count % 6 == 0 && mesh.indices.count % 3 == 0)
        check("\(kind) indices stay inside the vertex buffer",
              mesh.indices.allSatisfy { Int($0) < vertexCount })

        var finite = true, inBounds = true, unitNormals = true
        for v in 0..<vertexCount {
            let k = v * 6
            let p = SIMD3<Float>(mesh.vertices[k], mesh.vertices[k + 1], mesh.vertices[k + 2])
            let n = SIMD3<Float>(mesh.vertices[k + 3], mesh.vertices[k + 4], mesh.vertices[k + 5])
            if !p.isFinite || !n.isFinite { finite = false }
            if p.x < -0.75 || p.x > 0.75 || p.y < -0.75 || p.y > 0.75 || p.z < -0.75 || p.z > 0.75 { inBounds = false }
            if abs(simd_length(n) - 1) > 1e-3 { unitNormals = false }
        }
        check("\(kind) positions and normals are finite", finite)
        check("\(kind) positions sit within [-0.75, 0.75]", inBounds)
        check("\(kind) normals are unit length", unitNormals)
    }
    print(failures == 0 ? "all shape tests passed" : "\(failures) shape checks failed")
    return failures == 0
}

private extension SIMD3 where Scalar == Float {
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

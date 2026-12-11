# Geometry contract (Claude <-> Codex split, 2026-12-11)

Scene JSON stays as it is. New part fields are read in `OREScene/StageShape.swift` and built in `ORERender`.

## New and existing part fields
| Field | Kind | Meaning |
|---|---|---|
| `points` [[x,y]], `depth` | `extrude` | Existing. Flat outline pushed along z. Do not change its behaviour. |
| `balls` [[x,y,z,r]], `sticks` [[x1,y1,z1,x2,y2,z2,r1,r2]], `blend` (0.05..1, default 0.3), `detail` (2..8) | `blob` | Smooth union of spheres and tapered capsules. Organs, cells, rocks, limbs, soft bodies. |
| `sections` [[[x,y,z]]] | `loft` | Existing. Curved or tapered cross-sections. Must accept 2+ sections of equal point count; reject (with a warning) otherwise. |
| `clip` [nx,ny,nz,d] | any closed part | Boolean cutaway: keep points with n.p <= d (part-local), seal the cut with a flat section face. Open parts are clipped without a face. |
| `thick` t | any part | Real shell: inner wall offset by t, rims sealed where the surface is open or clipped. t >= half the thinnest extent gives a solid part plus a warning. |
| `cut`/`cutAt` | revolved parts | Existing angular cutaway. Keep. |

## Interfaces (ORERender, internal)
- `StageGenerators.shaped(kind, shape)` stays the only entry. New cases call new files; post-passes `clip` then `thick` run after the base mesh and before the axis turn.
- Every new builder returns `(MeshData, [String])`: the mesh plus human-readable warnings. `shaped` writes each warning to stderr as `geometry: <kind>: <warning>`. Never throw, never return an empty mesh silently.
- `MeshValidation.check(_ mesh: MeshData) -> MeshReport` (non-finite values, degenerate triangles, open edges, inconsistent winding). Used by tests and by `shaped` in debug logging.
- Part identity is the part's name/index. Geometry operations never rename or reorder parts.

## Materials
`StageMaterial`: add matte soft finishes `flesh`, `fabric`, `skin`, `foam` (and keep `rubber`): low specular, high roughness. Sharp-edged parts keep `bevel` 0.

## Ownership
- Codex (worktree `../render-engine-v2-geometry`, branch `feat/geometry-kernel`): new files `ORERender/GeometryBlob.swift`, `GeometryClip.swift`, `GeometryShell.swift`, `MeshValidation.swift`, `GeometrySelfTests.swift`; edits limited to the `shaped` switch and post-pass in `StageGenerators.swift`, new field decoding in `StageShape.swift`, the `partKinds` set in `OREAgent/SceneValidator.swift`, finishes in `StageMaterial.swift`, one registration line in `StageSelfTests.swift`; fixtures in `Samples/geometry/`.
- Claude (branch `feat/clicky-video-tuning`): everything else: prompts and profiles, scene planning and repairs (`StageBuilder`, `*Repair.swift`), labels (`LabelLayout`, `LabelAnchors`), ink compositing (`Ink*`, `PaperPass`), live app, providers, reference lookup, photo card.
- Neither side edits the other's files. Integration is a merge of `feat/geometry-kernel` after Claude reviews the diff.

# Compact scene language (relations, not coordinates)

Goal: fewer output tokens, a faster first drawing, and no floating or mis-stacked parts. The model names parts, sizes and
how each part relates to another; a solver turns that into positioned parts for the existing renderer.

## Where it goes
Inside the usual beat JSON, a stage mark may carry `"parts"` as an array of STRINGS instead of objects:
`{"do":"stage3d","stageID":"s1","parts":["cyl ground r=10 h=0.3 mat=stone", "arcade facade r=9.5 h=3 n=80 storeys=3 on=ground"]}`
Object parts keep working; a stage may mix both.

## One part per string
`<kind> <name> [key=value ...] [relation=target[:side]] [@step]`
- kind: any existing kind (box, cyl, tube, cone, frustum, sphere, capsule, torus, lathe, extrude, blob, gear, spring, ...) or a
  high-level kind below.
- numbers: `r h w d top inner n storeys len taper blend thick` (world units, one scale for the whole model).
- strings: `mat=stone color=#aabbcc axis=x shape=arch|bean|egg|cone`.
- list values: `profile=0,0;2,0;2,1` (lathe), `points=...` (extrude), `balls=...`, `sticks=...` (blob), `;` between points.
- `@k`: build step k (0 is the first block).
- motion stays as today: `spin=y:2 bob=0.3`.

## Relations (exactly one per part, the first part has none or `at=x,y,z`)
| relation | meaning |
|---|---|
| `on=T` | rests on top of T, centred on it |
| `under=T` | hangs under T |
| `inside=T` | centred inside T (same base height) |
| `around=T` | a ring around T (its radius follows T's outer size) |
| `attach=T:side` | touches T's side face: left, right, front, back, top, bottom |
| `at=x,y,z` | absolute position (only when no relation fits) |
Optional `offset=x,z` shifts within the relation (fraction of T's size, -1..1).

## High-level kinds (expand into existing kinds)
| kind | params | expands to |
|---|---|---|
| `arcade` | r, h, n, storeys, thick | per storey: a ring of extruded arch bays (around), stacked, oval with `stretch` |
| `tower` | r, h, storeys, taper | stacked frustums shrinking by taper per storey |
| `bowl` | r, inner, h, steps | stepped lathe with thick (seating, terraces) |
| `limb` | len, r, taper, n | blob of tapered sticks along its axis (arms, tentacles, legs, tails) |
| `body` | r, len, shape | blob of balls (bean, egg, cone) |

## Interfaces
- `OREScene/CompactPart.swift` (Claude): `struct CompactPart { kind, name, numbers: [String: Double], strings: [String: String],
  lists: [String: [[Double]]], relation: (kind: String, target: String, side: String?)?, offset: [Double]?, at: [Double]?, step: Int? }`
  and `CompactPart.parse(_ line: String) -> (CompactPart?, String?)` (part, or a reason).
- `OREScene/StageSolver.swift` (Codex): `StageSolver.solve(_ parts: [CompactPart]) -> (parts: [StagePartMotion], warnings: [String])`.
  Expands high-level kinds, sizes and positions every part from its relation using part bounds, keeps names (labels use them;
  expanded pieces are named `<name>`, `<name>_2`, ...). Unknown target: warn and place at the origin, never drop.
- Integration (Claude): the stage-mark decoder sends string parts through parse then solve; prompt; A/B against JSON parts.

# Cursor body, mark draw-on and pill motion

Source key: OBSERVED = seen in the owner's recordings or the reverse-engineering notes; CHOICE = ours, because the original Swift constants are unrecoverable.

## Gooey cursor body (`Sources/ORECursor/GooeyBody.swift`)

| Constant | Value | Source |
|---|---|---|
| Two-circle body that stretches and pinches along the travel angle, merges into the triangle on landing | n/a | OBSERVED |
| Rest radius | 6 pt (same area as the size-16 triangle) | CHOICE |
| Field | metaball, r1^2/d1^2 + r2^2/d2^2 = 2 (exact circle at rest, smooth neck) | CHOICE |
| Max centre separation | 10 pt | CHOICE |
| Stretch vs speed | smoothstep(speed / 1100), capped at 1 | CHOICE (longest flights peak near 1200 pt/s) |
| Trailing circle shrink | 30 percent at the cap, applied as s squared | CHOICE |
| Leading circle growth | 4 percent at the cap | CHOICE |
| Take-off morph (triangle to blob) | 0.10 s | CHOICE |
| Landing morph (blob to triangle) | 0.18 s, exactly the triangle at the end | OBSERVED ~0.18 |
| Outline | 96 points, fixed count; sampled triangle includes vertices and base middle so the morph is point-wise | CHOICE |

The blob is used only while a `GuideFlight` runs (`CompanionMotion.Frame.flight` is non-nil); at rest the body is the existing triangle. Ghost, listening ticks, thinking dots and colour rule are untouched. The old unused `GuidingCursorWindow` was not changed.

## Mark draw-on (`Sources/OREScene/MarkDrawOn.swift`, `Sources/ORERender/Animation/MarkReveal.swift`)

| Mark | Duration | Curve | Source |
|---|---|---|---|
| capsule | 0.45 s | ease-out cubic with a 4 percent bump, starts at the left end | duration OBSERVED, curve CHOICE |
| underline | 0.30 s | ease-out quad, left to right | duration OBSERVED, curve CHOICE |
| ring / marquee | 0.55 s | ease-out cubic | duration OBSERVED, curve CHOICE |
| dash phase | 14 pt/s | n/a | OBSERVED |
| tag pop | 0.25 s, scale 0.7 to 1.04 to 1, spring zeta 0.54, omega 31.1, fade-in 0.1 s | | duration and scale OBSERVED, spring CHOICE |

The renderer feeds the curve value into the existing stroke reveal (progress along the stroke length), so the partial stroke is exact. The capsule overshoot is the raw curve exceeding 1 and is clamped: it shows as the loop closing slightly early, not as the pen running past the start (honest limitation). Default durations come from `SceneValidator.timing`.

## Cursor leads marks (`PenPath.arrivalLead`)

Between marks the pen finishes its glide 0.18 s (or 60 percent of the gap, if smaller) before the next mark starts and waits there. Ring, capsule, underline and tag marks have an advance of duration + 0.22 s so a gap exists. If marks still overlap, the pen jumps, as before. The first mark of a scene has no earlier position; the live guide flight covers that.

## Pills (`Sources/OREApp/PillMotion.swift`)

Stagger 0.08 s (Clear last), spring zeta 0.62, omega 30 (about 8 percent overshoot, settled under 0.5 s), start 20 pt above and scale 0.82, fade-in 0.14 s, fade-out 0.18 s. All CHOICE except the order and stagger idea (OBSERVED). `PillMotion.appear/disappear` remain the single swap point; `PillDrop` holds the pure poses.

## Preview

`ore anim-cursor-frames <dir>` writes gooey-flight, gooey-path, marks-draw-on and pills-drop PNGs, light and dark.

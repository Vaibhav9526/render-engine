# 3D labels, turntable and entry: constants

Code: `Sources/ORERender/Animation/` (`LabelWriteOn.swift`, `TurntableMotion.swift`, `StageEntry.swift`). Checks: `Sources/ore/AnimLabelTests.swift`. Preview: `ore anim-frames <dir>`.

Source column: OBSERVED = seen in the owner's recording of the real product (docs/reference-recording-notes-2.md); BRIEF = number given in the task; CHOICE = our design, no measurement behind it.

## Label write-on (`LabelWriteOn`)

| Constant | Value | Source |
|---|---|---|
| Labels are plain handwriting with a thin leader, written letter by letter while the leader draws, one label per spoken part | n/a | OBSERVED (a frame shows "Exhau" mid-word) |
| `charactersPerSecond` | 24 (12 letters in 0.5 s) | BRIEF (carried from the earlier stand-in) |
| Per-letter ease-out | pen position inside a letter = 1 - (1 - t)^2 | CHOICE |
| `leaderDuration` | 0.35 s, cubic ease-out, from the part outward to the label | BRIEF |
| `textLead` | 0.06 s: leader starts just before the first letter | CHOICE |
| `overshootPoints` / `settleDuration` | 1.5 pt, half sine over 0.14 s after the leader lands | BRIEF (1 to 2 pt), duration CHOICE |
| Newest letter heavier | shader `ink_note`: ink within 2 letters behind the pen gets +55 percent coverage on edge pixels (`penStrength` 1 while writing) | CHOICE |
| `penFade` | 0.16 s after the last letter | CHOICE |

How the reveal works: the text map's red channel (reveal order) is built per letter (`InkTextureBuilder.glyphColumns`): letter k of N covers k/N...(k+1)/N, linear in x inside it, with edges from CoreText caret offsets per grapheme cluster. So ASCII, accents, CJK and emoji get one unit per `String.count` character. For right-to-left or mixed text the caret offsets are not increasing and `glyphEdges` returns nil: the map falls back to a plain left to right sweep. The shader is unchanged apart from a new `ink_note` fragment; no per-frame cost beyond one uniform.

## Turntable (`TurntableMotion`)

Used only for models with no cutaway and no authored orbit (`StudioStage`). Cutaways keep the +-35 degree sway over 24 s; an authored `orbit` stays a constant rate (the spin-stability test uses 12 s per turn this way).

| Constant | Value | Source |
|---|---|---|
| `secondsPerTurn` | 8 | BRIEF (recording shows a slow constant turn) |
| `easeIn` | 1.5 s smoothstep speed ramp | CHOICE |
| `pitchAmplitude` / `pitchPeriod` | 2 degrees / 6 s | BRIEF |

The pitch wobble nods the camera only; the fitted distance table stays at the nominal elevation (the sheet occupancy margin absorbs 2 degrees).

## Card and stage entry (`StageEntry`)

| Constant | Value | Source |
|---|---|---|
| Card scale and fade | 0.94 to 1, 0.45 s, cubic ease-out | OBSERVED (card scales and fades in); numbers BRIEF |
| Stage fade | 0.35 s | existing code (`StageTiming.fade`) |
| Part growth | starts (i + 1) * 0.12 s after stage start, takes 0.65 s, smoothstep | existing code, checked |
| Label gate | a label starts no earlier than its part's growth end: stageOrigin + (i + 1) * 0.12 + 0.65 | CHOICE |

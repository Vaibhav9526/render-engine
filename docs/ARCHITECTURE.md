# ORE v2 architecture

A clean restart. The v1 code stays on `feat/app-shell` (PR #40) as reference; nothing is deleted. Port a piece only after
reading it, and only with a test or a render that shows it works.

## Modules (dependencies point down only)
| Module | Owns | Must not |
|---|---|---|
| OREScene | marks, beats, timeline, media clock, scene validation | import AppKit or Metal |
| ORERender | Metal ink + paper + 3D stage, overlay window | know about voice or the model |
| OREVoice | ElevenLabs streaming TTS and STT, word events | draw anything |
| ORECursor | follow, flight, landing, name bubble, multi-monitor mapping | own a timeline |
| OREAgent | Codex app-server session, beat stream parser, repairs | touch the screen |
| OREApp | menu bar, notch, settings, permissions, push to talk | contain rendering or timing logic |

## Principles
1. One clock: audio playback position drives everything (marks, cursor, captions). No timers for sync.
2. Continuous voice: the next phrase is requested before the current one ends and scheduled back to back (no per-beat gap).
3. Every module has a self-test that runs headless; renders are checked by looking at them.
4. Look and feel follow Clicky (fonts, cursor, logo, colours from public heyclicky.com assets, recorded in PROVENANCE.md).
5. Honest status: README lists what works, what is unverified, what is missing.

## Work split
- Assets and style tokens: branch `feat/clicky-reference-assets`
- Cursor: branch `feat/guiding-cursor` (ORECursor)
- Voice, scene and timeline: OREScene + OREVoice
- Render (ink, paper, 3D): ORERender, from the REA specs by the judge session

## 3D stage: part bounds, framing and the cutaway sway
- **Bounds come from the real meshes.** Parts are generated at their final size (`StageGenerators`), so nothing may assume a unit mesh times `scale`.
  `MeshIndex` (ORERender) keeps each generated mesh's bounds, outline points, surface samples and a chunked triangle index. Label occlusion
  (`LabelAnchors`) is a ray test against those triangles, so hollow shells, rings, lathe profiles, blade rows and copies are what they really are.
  The silhouette used for label columns (`LabelSilhouette`) uses the same outline points.
- **Sheet sizing.** `StageRepair.approximateBounds` (OREScene, no Metal) predicts the generators' bounds; `StageBuilder.extents` uses it, and
  the self-tests check it against the real meshes. `sheetRect` adds `labelRoom` (30 percent) to a wide model's width for its label columns.
- **Camera fit.** `StageFraming` fits the visible extents at the current yaw (not the bounding cylinder of a whole turn), centred, so a long thin
  model fills its sheet. The fit is tabulated over every yaw the camera reaches and eased: offsets are blurred, distance is max-filtered then blurred,
  so it never drops below what a yaw needs (nothing clips) and does not pump.
- **Cutaways.** When any part has `cut` and the model gives no `camera.orbit`, the turntable is replaced by a slow sway of plus or minus 35 degrees
  (24 s period) around the cut side (found from the mesh: opposite the surviving material). `camera.orbit` of 0 holds that cut-facing view; a nonzero
  orbit turns the full way as asked. Models with no `cut` still turn the whole way round by default.

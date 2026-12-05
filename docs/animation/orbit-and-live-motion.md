# Orbit control and live motion

Two features of the 3D card: the person can move the model with the mouse, and the model moves while it is being drawn and
spoken.

## 1. Orbit control

Files: `Sources/ORERender/Animation/OrbitControl.swift` (pure state machine, `StageUserView`, `OrbitHitTest`),
`StageInputView.swift` (mouse events), `InkLive.swift` (window wiring), `StudioGeometry.swift` (`StageFraming.camera(user:)`).

| Input | Effect |
| --- | --- |
| Drag | yaw 0.008 rad per point sideways, pitch 0.006 rad per point up or down |
| Scroll or pinch | zoom, `exp(0.004 * delta)` for trackpads, `exp(0.05 * delta)` for wheels, or `1 + magnification` |
| Double-click | ease back to the authored view (time constant 0.12 s) |
| Escape | unchanged (global hot key, dismisses the drawing) |

Constants: pitch clamp 80 degrees, zoom 0.6x to 2.5x (eased, time constant 0.07 s), release inertia
`exp(-3.2 t)` (rests below 0.02 rad/s, capped at 12 rad/s), turntable paused while held and 2.0 s after release, then back to
full speed over 1.0 s (smoothstep).

How it works:

- The camera is the authored camera (turntable, sway or fixed) plus an additive offset: `yaw = authored(autoTime) + user.yaw`,
  `tilt = elevation + wobble + user.pitch` (clamped to 85 degrees so the basis stays defined), `distance = fit / zoom`.
- No jump on resume: the automatic camera runs on its own clock `autoTime = stageTime - paused`, where `paused` accumulates
  `(1 - weight) * dStage`. The weight is 0 while held, 0 for 2 s, then smoothly 1. The clock is therefore continuous and the
  turntable continues from the dragged orientation.
- Framing: the fit (distance and centring) is tabulated per yaw at the authored elevation. During a drag the fit uses the
  projected bounds at the current yaw and pitch. It blends in over the first 0.12 rad of offset so the first touch keeps the
  authored framing. The ground shadow fades as the view crosses level or the eye approaches the ground plane.
- Labels: anchors, occlusion and fading use the same `StudioStage.frame`, so they follow the same camera. While the view is
  turned, the label columns use the silhouette over a whole turn of yaw at the user's pitch and zoom (cached per 0.05 rad and
  0.05 zoom). Column positions ease toward those targets. A visible anchor stays selected until a candidate improves the
  distance to the part centre by more than 8 points and 15%. If the old point becomes hidden, the selection changes
  immediately. The leader eases towards the selected point over about 120 ms, with a speed cap on longer moves.
- Mouse events: the overlay window is click-through (`ignoresMouseEvents`). Each frame the pointer position is polled; when it is
  inside the 3D sheet rectangle (`OrbitHitTest.accepts`, canvas to window mapping, AppKit y flip) and a 3D card is visible, the
  window takes events; a drag that began on the card keeps them. Elsewhere clicks pass through. Dismiss and hide turn events
  off and reset the orbit.

`ore orbit-frames <dir> [beats.jsonl]` renders the turbofan at yaw 0, 60, 120, 180, 240, 300 and a pitched view (55 degrees)
as a simulated drag (21 frames at 30 fps, eased, then released), with labels ([contact sheet](../images/orbit-after.png)).

## 2. Live motion

What existed: `StagePartMotion` decoded `spin`, `bob` and `delay` but nothing used them; the renderer's `StagePartAction`
(spin, bob, move) was never created from the model's JSON; only `pose` keyframes moved parts. Now:

Part `loop` (up to 4 per part), starting the moment the part has finished growing in (`StageEmitter.grownAt(index:)`, equal to
`StageEntry.partGrown`), amplitudes easing in over 0.4 s:

| type | fields | effect |
| --- | --- | --- |
| spin | axis, period (0.2..60) | steady rotation, eased start |
| bob | axis, amp, period | sinusoidal offset |
| pulse | amp, period | scale 1 +- amp |
| flow | path (2..12 points), period, from, to, fall, count (1..6) | the part slides along the path and loops; hidden outside `from..to` of the cycle; shrinks in and out at the ends; `fall` accelerates like a falling drop |
| ripple | period, amp (final radius factor), from, to, count (1..6) | a torus expands in x and z and fades (a translucent part from the start) |

`count` expands into separate parts with phases spread over the cycle (for example 4 lava blobs, 3 rings). The old `spin` and
`bob` fields become loops.

Stage `emitters` (up to 3 per stage, up to 300 particles each): `pos`, `dir`, `spread`, `radius`, `speed [min,max]`, `life`
(0.2..6 s), `rate` (live count = rate * life, capped), `gravity`, `drag`, `size [start,end]`, `color [from,to]` (hex, with or
without `#`), `alpha [start,end]`, `glow`, `after` (a part name; the emitter starts once that part has grown in) or `start`.
Particles are a pure function of the stage clock. For a continuous spray, slot k is reborn every `life` seconds, offset by
`k * life / count`. With `period` set, the slots launch together within a burst of at most 40 ms and wait for the next cycle.
Launch direction, speed and spawn point are hashed from (seed, slot, cycle), so snapshots, live frames and seeks agree.
Visible sprites are sorted back to front across emitters. Opaque depth rejects hidden pixels. The nearest transparent
surface depth splits particles into pixels that blend under or over the transparent parts. Glow sprites have a hot core.

Clock: every loop and emitter is a function of the one stage clock that the audio-driven timeline already supplies
(`InkRenderer.stageElapsed`). Nothing has state, so there is nothing to stop: when the drawing is dismissed the window freezes
the last frame for the peel and then hides, and the loops stop with it.

Validation (`SceneValidator`, `StagePartLoop.problem`, `StageEmitter.problem`): bad ranges drop that loop or emitter (never the
whole stage), at most 4 loops per part, 3 emitters per stage, `max` clamped to 300.

Prompt: a short section in `AgentPrompt.swift`; the whole prompt (`ore prompt | wc -c`) is 17733 characters (limit 24000).

The [volcano sample](../../Samples/live-motion-volcano.jsonl) exposes a translucent groundwater layer and grows the
magma chamber before the central vent. The [fountain sample](../../Samples/live-motion-fountain.jsonl) launches a
splash burst and a soft-edged ripple at every landing. See the [motion contact sheet](../images/live-motion-after.png),
rendered with `ore live-frames <beats.jsonl> <dir> <first> <last>`.

The volcano sets `camera.fitModel` to size the sheet and camera to the moving mesh. The eruption still contributes to
the near and far clipping planes. The fitted model covers roughly 70% of the sheet width.

## Verified and not verified

Verified (selftest, `ore selftest`): orbit clamping, inertia decay, resume continuity and pause, NaN safety, reset, hit-test
mapping, user camera finite over a yaw, pitch and zoom grid, anchors follow the user camera, loops (flow window and fall,
ripple expansion and fade, bob and pulse bounds, spin easing), particle determinism and the 300 cap, validator limits, builder
expansion, renders at extreme user views.

The 147-frame turbofan replay moved visible labels and leaders by at most 10.0 points per frame. The projected
size at 55° was 0.871 times the size at 0°. Headless pixel checks exercise the ground shadow and particle depth.

The median of five alternating `ore bench-live Samples/ink-stage-labels.json` runs was 2.58 ms per frame on main
and 2.56 ms after the changes, including GPU work. With the original volcano sample, throughput was 1.95 ms on main
and 1.97 ms on this branch at 10 s. The larger volcano cutaway with the new water layer took 5.61 ms per frame.

### Known problems

- Real mouse and trackpad handling still needs a live-window check. Headless checks exercise the orbit control and hit test.
- The cursor does not change to a hand over the card.
- Particle compositing uses the nearest transparent surface at each pixel. Particles between overlapping transparent
  objects may blend under a farther layer.

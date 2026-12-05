# Sound effects for drawings

General effects (slides, thuds, clacks, drips, gear ticks, fan air, motor hum) that make a drawing feel physical. Nothing here
was judged by ear: the cues were not tuned by ear either (see `Sources/OREApp/Resources/Sounds/README.md`), and no audio was
played while building this. What is verified is the plan (the timelines below, the self-tests) and that the director sends the
right calls to a fake output.

## Pieces

- `SoundScore` (`Sources/OREScene/SoundScore.swift`): a pure function of an `InkScene`. It returns one-shots (time, cue, gain),
  segments (loops and slides: start, end, cue, gain), the narration windows and the ducking curve. Each event carries a `because`
  string that names the part and the rule.
- `SoundDirector` (`Sources/OREApp/SoundDirector.swift`): plays a score against the audio-driven scene clock
  (`LiveInk.onClock`, called from the same tick that drives the pen). Output goes through `SfxOutput`; `SoundPlayer` implements it
  with per-cue gain and up to two simultaneous effect loops next to the old single pen/marker loop (`setLoop` is unchanged).
- Escape, a new question, the end of the drawing: `stopAll` / `reset` fade every effect loop out. The sticky peel is not touched.
- Settings: a "Sound effects" toggle, default ON (`ore.soundEffects`). It mutes these effects only; the pen and marker sounds stay.
- `ore sfx-score <beats.jsonl|scene.json>` prints the timeline and the director's cost per tick.

## Heuristics (all conservative; a model hint wins)

| Rule | Condition | Result |
| --- | --- | --- |
| Landing | part not riding another (`parent`), material metal/stone/wood (or an unknown material with a name such as anvil, boulder, slab, base), largest dimension at least 1.0 and at least 45% of the model's largest extent | `thud_heavy` at the grow-in time `StageEmitter.grownAt(index)`, gain 0.22 to 0.40; at most 3 per stage, the largest first |
| Move | part with `pose` keys (turn of 3 degrees or more over more than 0.05 s) or a `move` action, named like a lever/beam/slider/rod/arm/door/piston..., or of a beam-like kind (box, cyl, capsule, wedge, piston) | segment for the length of the move: `slide_smooth` for glass/plastic/water/liquid/ice/rubber, else `slide_hard`; gain 0.10 + 0.25 * speed/45 (speed in degrees per second) |
| Stop | the move ends and the next key holds (turn under 1 degree) or it is the last key, speed at least 4 | `metal_clink` for metal, glass, plastic; else `clack_wood`; gain 0.16 + 0.16 * speed/45 |
| Spin: gears | `spin` loop; name or kind says gear, cog, ratchet, clock, escapement, sprocket, pawl, watch, tick (kind `gear`) | `gear_tick_loop` |
| Spin: motors | motor, rotor, turbine, shaft, generator, armature, crank, engine, axle, flywheel, spindle | `motor_hum_loop` |
| Spin: fans | fan, propeller, prop, blade, impeller, vane, windmill (tested after the motor words, so "rotor blade" hums) | `air_whoosh_loop` |
| Spin level | all spin loops | gain 0.12 + 0.18 * min(1, revolutions per second / 2); starts 0.4 s after the part lands (the stage's ease-in); one segment per cue for the whole model |
| Ripple | `ripple` loop whose name does not say lava, magma, fire, ember, ash, spark, smoke, sound, signal, radio, light, shock | `water_drip` where each ring is born (cycle fraction `from`, shifted by the copy's phase), gain 0.20 |
| Drop | `flow` loop whose name or material says water, drop, drip, rain, liquid, splash, fountain, tear, pond, puddle | `water_drip` where the drop lands (cycle fraction `to`), gain 0.26 |
| Emitters | | no sound |

Global limits (constants in `SoundScore`): base gain at most 0.40 (global quiet; the older cues play at 0.56); at most 2 loops or
slides audible at once (the loudest are kept, then the earlier); at most 6 one-shots in any second (earlier ones win); one-shots of
one cue within 0.15 s merge into the louder one (this is how a falling drop and the ring it makes become one drip); segments shorter
than 0.25 s are dropped; loops end 1.5 s after the last sentence (or the answer end); a one-shot that is more than 0.3 s late when
its turn comes (a stalled clock) is skipped instead of played late.

Ducking: while a sentence plays (the beat's `say` is not empty, over its line duration) every effect is at 0.5012 of its level
(minus 6 dB). The duck eases in over 0.10 s before the sentence and out over 0.60 s after it. One-shots use the duck at their own
time; segments get their level updated while they play (changes under 0.015 are not sent).

## Model hint

`"sfx"` on a stage part or a mark: `none` (silence that part; on a `stage3d` mark the whole stage), or one of `slide_hard
slide_smooth thud_heavy clack_wood metal_clink water_drip gear_tick_loop air_whoosh_loop motor_hum_loop` (camelCase and any case
are accepted and normalised). `SceneValidator` drops unknown names and keeps at most 8 hints per stage. A hint replaces the
heuristic for that part (a loop cue on a moving or spinning part loops over it; a one-shot cue marks its landing or its stops; on
a part that does nothing the cue plays at its landing). A mark's own hint plays at the moment that mark is drawn. The prompt has
one line for it (`ore prompt | wc -c`: 22251, limit 24000).

## Timelines

Printed by `ore sfx-score` (scene clock in seconds; "ducked" is the level actually played; the jsonl samples use 3 s per sentence,
`window-lever.json` has its own durations).

### live-motion-volcano.jsonl

```
scene live-motion-volcano.jsonl: stageStart 6.0, horizon 16.50 s, narration 0.0-3.0 3.0-6.0 6.0-9.0 9.0-12.0 12.0-15.0
time    cue               gain(base) gain(ducked)  why
  7.25  thud_heavy        0.31       0.16          volcanic_rock lands (heavy, large)
  7.49  thud_heavy        0.40       0.20          bedrock lands (heavy, large)
director: 990 frames, 0.03 microseconds per tick
```

### live-motion-fountain.jsonl

```
scene live-motion-fountain.jsonl: stageStart 6.0, horizon 13.50 s, narration 0.0-3.0 3.0-6.0 6.0-9.0 9.0-12.0
time    cue               gain(base) gain(ducked)  why
  7.89  water_drip        0.20       0.10          ripple ripple impact
  8.45  water_drip        0.26       0.13          drop flow impact
  9.61  water_drip        0.20       0.10          ripple ripple impact
 10.29  water_drip        0.20       0.10          ripple ripple impact
 10.85  water_drip        0.26       0.13          drop flow impact
 12.01  water_drip        0.20       0.10          ripple ripple impact
 12.69  water_drip        0.20       0.20          ripple ripple impact
 13.25  water_drip        0.26       0.26          drop flow impact
director: 810 frames, 0.03 microseconds per tick
```

### turbofan-labelled.jsonl

```
scene turbofan-labelled.jsonl: stageStart 0.0, horizon 7.50 s, narration 0.0-3.0 3.0-6.0
time    cue               gain(base) gain(ducked)  why
  1.01  thud_heavy        0.38       0.19          nacelle lands (heavy, large)
  1.61  thud_heavy        0.36       0.18          shaft lands (heavy, large)
director: 450 frames, 0.03 microseconds per tick
```

### window-lever.json

```
scene window-lever.json: stageStart 0.0, horizon 9.50 s, narration 0.0-1.6 1.6-3.8 3.8-6.0 6.0-8.0
time    cue               gain(base) gain(ducked)  why
  0.89  thud_heavy        0.40       0.20          part 2 (box) lands (heavy, large)
  1.00  slide_hard ON     0.16       0.08          part 2 (box) moves (speed 12)
  2.20  clack_wood        0.20       0.10          part 2 (box) stops
  2.20  slide_hard OFF    
  3.00  slide_hard ON     0.17       0.09          part 2 (box) moves (speed 13)
  4.10  clack_wood        0.21       0.10          part 2 (box) stops
  4.10  slide_hard OFF    
  5.00  slide_hard ON     0.16       0.08          part 2 (box) moves (speed 12)
  6.20  clack_wood        0.20       0.10          part 2 (box) stops
  6.20  slide_hard OFF    
director: 570 frames, 0.15 microseconds per tick
```

What the four show: the volcano and turbofan samples have no gear or fan spin loops and their lava is not water, so they only
get thuds for their large steel/rock parts (a thud for the turbofan's shaft is arguable). The fountain gets a drip at each ring and
at each landing of the drop (they coincide and merge). The lever gets a thud when its beam lands, then a slide and a clack for each
of its three moves. Gear, motor and fan loops and the 2-loop cap are exercised by the self-tests only, not by these samples.

## Not verified

- Nothing was heard. Levels, the 6 dB duck, the 0.4 s loop start and the thresholds were chosen by reasoning, not by ear.
- Sync with the real stage was not run live: the score assumes the stage clock is the scene clock minus `stageStart` (a stage whose
  window starts later would be early), and the live scene is rebuilt as sentence lengths arrive, so planned times shift a little
  until the real lengths are known.
- `SoundPlayer` loops and gains were not exercised with real files (tests use a recording output). A one-shot restarts its cue's
  player, so two drips closer than the sample length cut each other.
- Cost: `ore bench-live` does not run the director (it renders frames only), so it cannot show the +3% limit; it printed 12.45 ms
  per frame (GPU included) on `Samples/ink-stage-labels.json` with this branch, and the renderer is not changed by it. The director
  itself costs 0.03 to 0.16 microseconds per tick against a recorder (printed by `sfx-score`); building the score on each scene
  rebuild was not timed separately.

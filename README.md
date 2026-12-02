# Overlay Render Engine (ORE)

A scripted sketch + 3D scene renderer that draws on a transparent, click-through overlay and keeps strokes
aligned with a spoken voiceover. Swift + Metal, macOS 14+. Original implementation; the architecture was
studied from HeyClicky's observable design (see `docs/`); no code, shaders or assets were copied (see CONTRIBUTING).

![demo frame](docs/images/demo.png)

## Run

    swift run ore-demo selftest                                   # scheduler checks (no GPU/audio)
    swift run ore-demo snapshot Samples/demo.json 28 out/a.png "#fbf7ee"   # one frame to PNG
    swift run -c release ore-demo run Samples/demo.json           # overlay + system voice
    swift run -c release ore-demo run Samples/demo.json --silent  # overlay, no audio

## How it works

- `Scene.swift`: JSON scene = beats; each beat has `say` text and the marks drawn while it is spoken.
- `Geometry.swift`: hand-drawn centrelines (seeded wobble, Catmull-Rom, tapered width).
- `Renderer.swift` + `Shaders.swift`: each stroke is rasterised once into a time map
  (r = pen-arrival time, g = 1 - coverage, min-blended). Animating a stroke is one uniform: `progress`.
  3D parts are lit meshes in a viewport; only transforms change per frame.
- `Timeline.swift`: fits strokes into the time of their phrase (lead 80 ms, tail 120 ms, slowdown <= 1.4x),
  re-fits unstarted strokes on every spoken word, and supports `atWord` to pin a stroke to a word.
- `Speech.swift`: `SpeechProvider` protocol. `SystemSpeech` (AVSpeechSynthesizer, per-word callbacks) and
  `SilentSpeech` are included. Plug an OpenAI/Gemini/ElevenLabs player in by reporting real first-audio time.
- `Overlay.swift`: borderless non-activating `NSPanel`, `CAMetalLayer`, `CADisplayLink`; renders for
  `targetTimestamp` (when the frame will be visible), triple-buffered.

## Stage labels and motion

See [Samples/stage-motion.json](Samples/stage-motion.json) for a complete scene. A stage mark can set a
`stageID`. Later 3D marks target that ID or the most recently declared stage. A part can set a positive
integer `id` (default is its one-based position in the stage) and a `parent` part ID. Use `kind: "group"`
for an invisible transform shared by its children.

- `label3d` takes `text`, a `partID` or world-space `anchor`, and optional `side` (`left` or `right`).
  With both `partID` and `anchor`, the anchor is a local offset from the part.
- `move` takes `motion.position` and an optional duration (default 0.8 s). `pose` also accepts
  `rotation`, `scale`, `visible`, `glow`, and `color`. Pose position and rotation default to a 0.35 s tween.
- `spin`, `bob`, `orbit`, `path`, and `pulse` use `motion.period` in seconds. Spin, bob, and orbit
  accept an `axis`, orbit accepts a `center`, and bob and pulse accept an `amplitude`. Path takes
  `points` and defaults to looping. Set `loop: false` to hold the final point.
- `camera` accepts `motion.turn`, `tilt`, `fov`, `zoom`, `target`, and `spin`. New motion angles
  are degrees and camera spin is degrees per second. Zoom is a multiplier.
- `tick3d` takes `tick` with one or more packed 14-float pose records. The field order and presence
  mask are in [the rendering spec](docs/clicky-rendering-spec.md#d-realtime-behavior).

Render a sample frame with:

    mkdir -p out
    swift run ore-demo snapshot Samples/stage-motion.json 28 out/stage-motion.png "#fbf7ee"

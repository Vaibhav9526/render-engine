# Overlay Render Engine (ORE)

A scripted sketch + 3D scene renderer that draws on a transparent, click-through overlay and keeps strokes
aligned with a spoken voiceover. Swift + Metal, macOS 14+. Original implementation; the architecture was
studied from HeyClicky's observable design (see `docs/`); no code, shaders or assets were copied (see CONTRIBUTING).

![demo frame](docs/images/demo.png)

## Run

    swift run ore-demo selftest                                   # scheduler checks (no GPU/audio)
    mkdir -p out
    swift run ore-demo snapshot Samples/demo.json 28 out/a.png "#fbf7ee"   # one frame to PNG
    swift run ore-demo snapshot Samples/paper.json 28 out/paper.png "#fbf7ee"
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

## Paper and ink marks

- `card` takes a `rect` in canvas points, optional `text` for the header, `board` (`plain`, `grid`, or `dot`), and optional `tint` (`gold`, `blue`, `red`, or `green`). Position writing marks in the card using their usual canvas coordinates.
- `fill` takes a `rect`, optional corner radius `r`, and optional `outline` color. Small fills use wash by default. Set `wash: false` for a clean edge.
- Set `tool` to `marker` for a broad stroke or `pencil` for grain. The existing `size` and `alpha` fields override the tool defaults. A `dot` takes `at` and an optional radius `r`.
- `highlight` swipes from left to right and uses multiply blending. Set `underlay: true` to draw below ink or `surface: "sky"` to use source-over blending.

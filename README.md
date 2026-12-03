# ORE v2

Clean restart of the Clicky-style drawing assistant. See [the architecture](docs/ARCHITECTURE.md).
The v1 implementation lives on `feat/app-shell`.

## Render ink, paper and labels

```sh
swift build -c release
.build/release/ore snapshot2d Samples/ink-paper.json 11 /tmp/ink-light.png '#faf7ee'
.build/release/ore snapshot2d Samples/ink-paper.json 11 /tmp/ink-dark.png '#191f29'
.build/release/ore snapshot2d Samples/ink-stage-labels.json 4 /tmp/stage-labels.png '#191f29'
```

The JSON canvas uses top-left points. Each beat contains `Mark` records with `kind`,
`duration` and `advance`; optional `lineDurations` supplies the measured spoken duration for
each beat. ORE uses `LinePlanner` to place and pace the marks. Straight strokes bow, pen
pressure tapers the ends, and the cached GPU time map reveals the path. Use `tool:"pencil"`
for grain or `halo:false` to drop the contrast halo.

Cards accept a tinted header, title, and `board:"grid"`, `"dot"` or `"plain"`. A `fill` or
`wash` mark makes a translucent textured area. The highlight swipe multiplies into
light backgrounds and uses translucent ink over dark ones. Body text uses Patrick Hand
and card titles and chips use Barlow. See the bundled SIL OFL notices.

The optional embedded `stage` uses the `snapshot3d` schema. A `label3d` mark takes a
one-based `partID`, an optional label `number` and a preferred chip position in `at`.
Its leader follows the projected centre as the figure turns. A static snapshot can supply
`anchor` when using a pre-rendered backdrop. Use a hex colour, `transparent`, or an image
path as the last argument. Live assistant wiring and visibility-aware leader routing are pending.

## Render a 3D stage

```sh
swift build -c release
.build/release/ore selftest
.build/release/ore snapshot3d Samples/stage3d.json 2.75 /tmp/stage.png '#faf7ee'
.build/release/ore snapshot3d Samples/stage3d.json 2.75 /tmp/stage-dark.png '#191f29'
.build/release/ore snapshot3d Samples/stage3d-engine.json 35 /tmp/engine.png '#faf7ee'
```

`snapshot3d` renders a PNG with Metal without opening a window. Use seconds since stage entry and an
sRGB `#rrggbb` background or `transparent`. Size defaults to 800 × 600. The scene carries a list of parts in
entry order. Each part accepts a `kind` (`box`, `roundedbox`, `cyl`/`cylinder`, `cone`, `frustum`, `tube`,
`sphere`, `hemisphere`, `capsule`, `torus`, `gear`, `spring`, `pipe`, `piston`, `valve`, `vase`),
optional `pos` and `scale` vectors, and `rot` in degrees. Positions are y-up. `mat` defaults to gloss.
Presets include steel, chrome, brass, gold, titanium, aluminium, iron, rubber, glass, water, wood, ceramic,
paper, gloss, soft, matte, metal, glow, plastic and paint. For tinting, use `paint:red`, a bare colour name,
or a separate `color` field. Unknown names keep the nearest defined choice in that chain or use the gloss default.
Explicit hex colours enter the renderer unchanged. Optional `roughness`, `metalness`, `clearcoat`
and `opacity` values use the 0–1 range.

The stage fades in over 0.35 s. Parts begin growing every 0.12 s and each growth lasts 0.65 s.
A 15° tilt and 35° vertical field of view frame the mesh extents while the camera turns.
The 0.7 spin setting is calibrated to about 34 seconds per revolution from the
reference's approximate speed note. Rendering uses room probes, SSAO, an object-only shadow, outlines
and AgX. The live assistant still needs to connect the stage to its timeline.

## Menu bar assistant

Run `swift run -c release ore assistant` to launch ORE in the menu bar. Open Permissions to allow Screen Recording and Microphone. Hold Control+Option to ask a question, or use Start listening in the ORE menu when Input Monitoring is unavailable.

Paste an ElevenLabs key into Settings and choose Remi, Rachel, or a custom voice ID. Remi is the default. ORE reads the key and voice from one Keychain record once per process and updates its in-memory copy on save or removal. `ELEVENLABS_API_KEY` and `ELEVENLABS_VOICE_ID` override the corresponding saved values.

The shell passes the recording to ElevenLabs, sends the transcript and pointer-display image to Codex, and starts voice requests on `sayReady`. The notch springs out from the camera cutout, or from the top centre on a display without one. Teal dashes follow the microphone while listening, magenta dots pulse while thinking, and orange bars follow the voice while speaking. The notch closes when the answer ends. The current caption word pops on a playback event, and onboarding cards enter in order. These animations respect Reduce Motion.

The shell plays sounds for listening, response completion, errors, and entering the speaking state. The [built-in cue set](Sources/OREApp/Resources/Sounds/README.md) also has pen, whoosh, card and pop effects for drawing callers. Missing sound files are silent.

Run `swift run -c release ore notch-preview /tmp/ore-preview` to export the shell surfaces without opening a window. Run `swift run -c release ore notch-frames /tmp/ore-notch-frames` for 12 PNGs that show the opening spring and the change from Listening to Thinking. [Reference artwork provenance](Sources/OREApp/Resources/Reference/PROVENANCE.md).

## Agent

`OREAgent` streams a Codex answer through a warm app server. Start narration on `sayReady`, receive drawable marks on `markReady`, and use the final `beatDone` to reconcile arrow repairs that needed a later target. All events use the same beat ID. If a malformed line follows a valid `say`, the parser closes that beat with the marks already accepted and resumes at the next line.

The agent accepts screenshot URLs and numbered display geometry from its caller. It carries screenshot cues as labelled `point` marks and removes them from speech. `OREScene.Mark` now carries optional drawing geometry, colors, stage data, and point coordinates alongside its original duration and advance.

Run the headless checks with `swift run -c release ore selftest`. Set `ORE_AGENT_TIMING=1` to log first delta, narration readiness, first mark, and beat completion in milliseconds.

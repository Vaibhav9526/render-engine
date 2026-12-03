# ORE v2

Clean restart of the Clicky-style drawing assistant. See [the architecture](docs/ARCHITECTURE.md).
The v1 implementation lives on `feat/app-shell`.

## Render a 3D stage

```sh
swift build -c release
.build/release/ore selftest
.build/release/ore snapshot3d Samples/stage3d.json 2.75 /tmp/stage.png '#faf7ee'
.build/release/ore snapshot3d Samples/stage3d.json 2.75 /tmp/stage-dark.png '#191f29'
```

`snapshot3d` renders a PNG with Metal without opening a window. Use seconds since stage entry and an
sRGB `#rrggbb` background or `transparent`. Size defaults to 800 × 600. The scene carries a list of parts in
entry order. Each part accepts a `kind` (`box`, `roundedbox`, `cyl`/`cylinder`, `cone`, `frustum`, `tube`,
`sphere`, `capsule`, `torus`), optional `pos` and `scale` vectors, and `rot` in degrees. Positions are
y-up. `mat` defaults to paint and accepts steel, chrome, brass, gold, rubber, glass, wood, ceramic, glow,
plastic, or paint. For tinting, use `paint:red`, a bare colour name, or a separate `color` field.
Explicit hex colours enter the renderer unchanged. Optional `roughness`, `metalness`, `clearcoat`
and `opacity` values use the 0–1 range.

The stage fades in over 0.35 s. Parts begin growing every 0.12 s and each growth lasts 0.65 s.
A 15° tilt and 35° vertical field of view frame the mesh extents while the camera turns.
The 0.7 spin setting is calibrated to about 34 seconds per revolution from the
reference's approximate speed note. Rendering uses room probes, SSAO, an object-only shadow, outlines
and AgX. The live assistant still needs to connect the stage to its timeline. Labels and paper-card
layout are pending.

## Menu bar assistant

Run `swift run -c release ore assistant` to launch ORE in the menu bar. Open Permissions to allow Screen Recording and Microphone. Hold Control+Option to ask a question, or use Start listening in the ORE menu when Input Monitoring is unavailable.

Paste an ElevenLabs key into Settings and save it to the macOS Keychain. ORE reads that credential once per process and refreshes its in-memory copy on save or removal. An `ELEVENLABS_API_KEY` environment value takes precedence.

The shell passes the recording to ElevenLabs, sends the transcript and pointer-display image to Codex, and starts voice requests on `sayReady`. The notch follows listening, thinking, and speaking. Captions highlight the current word from playback events. Drawing and gesture overlays have separate integration work.

Run `swift run -c release ore notch-preview /tmp/ore-preview` to export the shell surfaces without opening a window. [Reference artwork provenance](Sources/OREApp/Resources/Reference/PROVENANCE.md).

## Agent

`OREAgent` streams a Codex answer through a warm app server. Start narration on `sayReady`, receive drawable marks on `markReady`, and use the final `beatDone` to reconcile arrow repairs that needed a later target. All events use the same beat ID. If a malformed line follows a valid `say`, the parser closes that beat with the marks already accepted and resumes at the next line.

The agent accepts screenshot URLs and numbered display geometry from its caller. It carries screenshot cues as labelled `point` marks and removes them from speech. `OREScene.Mark` now carries optional drawing geometry, colors, stage data, and point coordinates alongside its original duration and advance.

Run the headless checks with `swift run -c release ore selftest`. Set `ORE_AGENT_TIMING=1` to log first delta, narration readiness, first mark, and beat completion in milliseconds.

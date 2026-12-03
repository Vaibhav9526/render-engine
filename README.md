# ORE v2

Clean restart of the Clicky-style drawing assistant. See [the architecture](docs/ARCHITECTURE.md). The v1 app lives on `feat/app-shell`.

## Agent

`OREAgent` streams a Codex answer through a warm app server. Start narration on `sayReady`, receive drawable marks on `markReady`, and use the final `beatDone` to reconcile arrow repairs that needed a later target. All events use the same beat ID. If a malformed line follows a valid `say`, the parser closes that beat with the marks already accepted and resumes at the next line.

The agent accepts screenshot URLs and numbered display geometry from its caller. It carries screenshot cues as labelled `point` marks and removes them from speech. `OREScene.Mark` now carries optional drawing geometry, colors, stage data, and point coordinates alongside its original duration and advance.

Run the headless checks with `swift run -c release ore selftest`. The v2 UI and live voice-to-render loop are still separate work.

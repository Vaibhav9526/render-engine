<div align="center">

# ORE

### A voice assistant for the Mac that sees your screen, points at it, and draws the answer.

Hold a key and ask. ORE answers out loud, flies a cursor to the right spot on your screen, underlines what matters, and
sketches or builds a lit 3D model with handwritten labels when a picture explains better than words.

<img src="docs/images/notch-states.png" alt="The notch pill growing out of the notch and changing from Listening to Thinking" width="720">

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black)](#requirements)
[![Swift](https://img.shields.io/badge/swift-5.9-orange)](#requirements)
[![Metal](https://img.shields.io/badge/renderer-Metal-blue)](docs/studio-rendering.md)
[![Self-checks](https://img.shields.io/badge/self--checks-999%20passing-brightgreen)](#quality-and-verification)

[Overview](#overview) · [Capabilities](#capabilities) · [Architecture](#architecture) · [Getting started](#getting-started) · [Model providers](#model-providers) · [Quality](#quality-and-verification) · [Status](#status-and-roadmap) · [Contributing](#contributing)

</div>

---

## Overview

Most assistants answer in a text box. ORE answers where you are working. It listens while you hold a shortcut, reads your screen
and the spot under your pointer, and replies with voice, a guiding cursor, pen-style marks on your real windows, and, for things
that have a shape or move, an interactive 3D model.

ORE is a native macOS application written in Swift with a custom Metal renderer. It has no web view and no Electron layer. Speech,
drawing and cursor motion are driven by one audio clock, so what you see is in step with what you hear.

> **Maturity: working prototype.** The core loop is built and covered by headless tests, and the full chain has been run from
> typed and spoken questions. A short list of desktop paths has not been verified by a person yet. They are listed in
> [Status and roadmap](#status-and-roadmap), not hidden.

## Capabilities

| Area | What you get |
|---|---|
| **Voice in** | Hold `Control` + `Option` + `Space` (no permission needed) or the bare `Control` + `Option` chord (Input Monitoring). Your question streams to ElevenLabs realtime speech to text while you talk, so only the last fraction of a second is left to transcribe. |
| **Voice out** | Streaming ElevenLabs speech, played gaplessly. The first sentence starts before the rest of the answer has been written. Greetings, thanks and "how are you" are answered instantly, with no model call. |
| **Sees your screen** | A screenshot and a scan of the real on-screen text are taken while you speak. Marks snap onto real words. Hold the keys and rest on or circle something to ask about that exact spot, including the button or field under it. |
| **Guiding cursor** | A blue companion that sits beside your pointer at all times. It shows listening bars, thinking dots, and flies to a target as a stretchy blob that merges back into the cursor. A name pill appears when it points at something named. |
| **Marks that draw themselves** | Capsules, underlines, dashed rings and boxes, arrows and tags, each drawn on over a fraction of a second, in time with the sentence that mentions them. |
| **Pen-drawn cards** | Window-style cards with felt-pen strokes, handwriting, and a contrast halo so ink reads on any backdrop. |
| **3D models that work** | Lit 3D scenes with materials, soft shadows and ambient occlusion on a sheet sized to the model. Parts turn, slide and rock the way the real mechanism does (a running piston engine, spinning fans and gears). Handwritten labels write in letter by letter and follow their parts. Drag to rotate; the model keeps turning while you explain. |
| **Any object, not just a library** | 35 authored assemblies (machines, anatomy, cells, astronomy, a Rubik's cube). Anything else is built from generators (revolved profiles, radial copies, cutaways) with optional web research for reference parts, and gets generic motion inferred from its part names. |
| **Draws what you asked for** | A subject guard names the exact object in the prompt and checks the finished drawing for it, so "draw a Rubik's cube" is not answered with a plain cube. Pictures appear only when they teach: not for greetings, opinions or facts with nothing to see. |
| **Dictation** | Hold `Control` + `Fn` (or `Control` + `Option` + `D`), speak, and the text is typed into the focused field. Digits for numbers, safe insertion, learned corrections, hands-free by double tap, and password fields refused. |
| **Sound design** | Writing sounds and general mechanical effects (slides, thuds, gear ticks, drips) generated with ElevenLabs, mixed under the narration. |
| **Choice of model** | Codex (default), opencode with DeepSeek, or Gemini, selectable in Settings and switched live without a restart. |
| **Memory** | The conversation is remembered across restarts, and three follow-up pills are offered after an answer. |
| **Escape** | Stops speech, drawing, cursor, captions and the notch at once. |

<table>
<tr>
<td><img src="docs/images/ink-and-cards.png" alt="Pen-drawn lever on paper cards"><br><sub>Pen ink on paper cards</sub></td>
<td><img src="docs/images/3d-labels.png" alt="A 3D assembly with numbered coloured labels"><br><sub>3D with numbered labels</sub></td>
</tr>
<tr>
<td><img src="docs/images/3d-sheets.png" alt="A 3D engine block and a tall mast, each on a white sheet sized to the model"><br><sub>The sheet follows the model's shape</sub></td>
<td><img src="docs/images/engine.png" alt="A small engine with pistons, springs and a gear"><br><sub>Studio lighting, materials, soft shadow</sub></td>
</tr>
<tr>
<td><img src="docs/images/pen-cursor.png" alt="Blue triangle cursor with a grey ghost on light and dark backgrounds"><br><sub>The guiding cursor</sub></td>
<td><img src="docs/images/spatial-trail.png" alt="Salmon marker trail"><br><sub>The hold-and-hover trail</sub></td>
</tr>
</table>

<sub>All images are renders from ORE's own offscreen renderer, not screenshots of a desktop.</sub>

## Architecture

ORE is split into one Swift module per concern. Dependencies point downward only.

```mermaid
flowchart LR
    K[Hold keys] --> M[Microphone] --> STT[ElevenLabs realtime speech to text]
    K --> S[Spatial context<br/>trail, crop, element]
    STT --> A[Model provider<br/>say first, then marks]
    S --> A
    SC[Screenshot + on-screen text] --> A
    A -->|say| Q[SayQueue] --> TTS[ElevenLabs streaming voice] --> P[Gapless player]
    A -->|marks| L[LiveInk + LinePlanner]
    P -->|audio clock| L
    L --> R[Metal: ink, paper, 3D stage]
    L --> C[Guide cursor]
    P --> N[Notch and captions]
```

| Module | Responsibility |
|---|---|
| `OREScene` | Marks, beats, timeline, line planning, pen paths, stage building, the assembly library, motion inference. No UI, no Metal. |
| `ORERender` | Metal ink, paper cards, the 3D studio (shadows, ambient occlusion, outlines), part loops and particles, label layout, live overlay window. |
| `OREVoice` | ElevenLabs streaming speech and transcription, gapless player, live microphone, device-change recovery. |
| `OREAgent` | Provider layer (Codex, opencode, Gemini, Gemini Live), prompt, beat stream parser, validator and repairs, subject guard, evaluation support. |
| `ORECursor` | The guide cursor, name pill, flight, colors. |
| `ORESpatial` | Pointer trail, gestures, screenshot crop, Accessibility element lookup. |
| `OREApp` | Menu bar, notch, settings, onboarding, hotkeys, sound effects, wiring. |

**Timing rules** ([full design](docs/voice-sync-design.md)):

1. **One clock.** The played-back audio position drives marks, cursor and captions. There are no sync timers.
2. **Voice and picture together.** A sentence is held until its beat's first mark is ready, so a drawing never arrives after the voice that describes it. The 3D scene runs on the wall clock, so it keeps moving while the ink clock waits.
3. **Back to back.** Sentences are synthesized in parallel and played on one audio node with no gaps.
4. **No word pinning.** Marks are spread across a sentence at a measured pace, never tied to "word N", which models count badly.

## Getting started

### Requirements

- macOS 14 or later
- Swift 5.9 or later. Command Line Tools are enough; Xcode is not needed.
- An [ElevenLabs](https://elevenlabs.io) API key
- One model route: the [Codex CLI](https://github.com/openai/codex) signed in (default), or a Gemini API key, or the opencode CLI

### Build and run

```sh
swift build -c release

export ELEVENLABS_API_KEY=...        # your own key; avoids Keychain prompts on rebuilt binaries
.build/release/ore assistant         # menu-bar app: hold Control+Option+Space and ask
```

No microphone? Ask through the whole chain from the terminal:

```sh
.build/release/ore ask "How does a crankshaft work?"
```

Open **Settings** from the menu bar to save keys in the Keychain, choose the voice, the cursor color, the model provider, and
whether sound effects play. Never commit keys; ORE reads them from the Keychain or the environment.

### Shortcuts

| Keys | Action |
|---|---|
| `Control` `Option` `Space` (hold) | Talk. No extra permission. |
| `Control` `Option` (hold) | Talk and paint the hover trail. Needs Input Monitoring. |
| `Control` `Fn` or `Control` `Option` `D` (hold) | Dictate into the focused field. |
| `Escape` | Stop the answer and clear the screen. |

## Model providers

| Provider | How to use | Streams | Sees the screen | Notes |
|---|---|---|---|---|
| **Codex** (default) | Signed-in Codex CLI. `ORE_CODEX_SERVICE_TIER=priority` selects the fast tier. | Yes | Yes | About 4.5 s to the model's first words. Best measured quality. |
| **Gemini** | Key in Settings or `GEMINI_API_KEY`. Pick `ORE_GEMINI_MODEL`. | Yes | Only if you enable "Send screenshots to Gemini" | Free-tier keys are limited per model per day, and Google may use free-tier prompts. The screenshot toggle is off by default. |
| **opencode** | opencode CLI, for example `deepseek-v4.1-flash-free`. | No (whole answer at the end) | No | Free and capable, but slower for drawings. |

Choose the provider in Settings (applies from the next question) or with `ORE_PROVIDER`, which overrides Settings.
Details and limits: [docs/providers.md](docs/providers.md). Experimental Gemini Live voice: [docs/gemini-live.md](docs/gemini-live.md).

## Quality and verification

- **999 headless self-checks and 11 audio checks** pass with `ore selftest` and `ore selftest-audio`: timing, parsing, validation, geometry, labels, assemblies, generators, hotkeys, spatial gestures, dictation, snapping, prompts, motion and provider selection.
- **Latency, measured on one Mac:** a greeting reaches first sound in about 0.5 s. A drawing answer reaches first sound in about 6 s with Codex in fast mode, dominated by the model's first output. Live frames encode in well under a millisecond on the main thread.
- **Evaluation layer.** `ore eval` scores each provider on a held-out suite of 10 objects the project never showed a model, with metrics for part coverage, proportions, label truth, narration alignment, voice, hallucination and blank renders. It also has per-provider profiles, gold exemplars and failure-driven rules. First recorded means (single runs, roughly plus or minus 10 points of noise), as score / share of checklist items passed: Codex 90.6 / 84.5, opencode 90.5 / 85.9, Gemini about 84 / 77. Nothing here is near 99 percent, and the loop adjusts prompts and repairs only; models are not fine-tuned. See [docs/evaluation.md](docs/evaluation.md).
- **Visual checks.** Renderer changes are looked at in offscreen frames (`ore snapshot-agent`, `ore anim-frames`, `ore orbit-frames`) before they are merged.

## Status and roadmap

**Built and verified headless or by measurement:** the voice loop, streaming speech, the beat parser and say-first timing, the Metal
ink and 3D renderer, labels, the assembly library, generic motion, the guide cursor, spatial context, dictation, sound effects,
provider switching, the evaluation layer.

**Not yet verified by a person on a real desktop:**

- the microphone and hotkey loop on every Mac, including Bluetooth headsets
- hold-and-hover on real apps and multiple displays
- how overlays look live beside real content, and the audible mix of sound effects
- Gemini Live audio, and dragging the 3D model with a real mouse

**Known limits:**

- Library objects other than the piston engine are authored as still poses; their motion comes from generic inference, not hand-built linkages.
- Objects built from generic parts are schematic. A sextant or a hand pump will not match a purpose-built model.
- Provider failures (for example a free-tier quota) do not yet show an on-screen message; the log at `/tmp/ore-assistant.log` has the detail.
- Several animation timings are our own choices where the original product's values cannot be recovered; each is marked observed or chosen in [docs/animation](docs/animation).

**Next:** automatic fallback between providers, on-screen provider errors, hand-built motion for more assemblies, and a single-target source layout.

## Repository layout

```
Sources/
  OREScene/    OREVoice/    OREAgent/    ORERender/
  ORECursor/   ORESpatial/  OREApp/      ore/         (command-line entry and self-tests)
Samples/       sample scenes and the evaluation suite
docs/          architecture, design notes, evaluation, provider and animation references
Tests/         package test target
```

Useful commands:

| Command | Purpose |
|---|---|
| `ore assistant` | The menu-bar app |
| `ore ask "..."` | Question to model to voice to live drawing, without a microphone |
| `ore selftest` / `selftest-audio` | Headless checks |
| `ore eval` | Score providers on the held-out suite |
| `ore turn-latency`, `bench-live` | Measure latency and frame cost |
| `ore snapshot-agent <beats.jsonl> <seconds> <out.png> <bg>` | Render the model's own output offscreen |
| `ore anim-frames`, `anim-cursor-frames`, `orbit-frames`, `pill-frames` | Frame strips of the animations |
| `ore spatial-check`, `spatial-live` | Check or try hold-and-hover on a real screen |
| `ore sfx-score` | Preview the sound-effect plan for a scene |

## Contributing

- One change per pull request, with a [Conventional Commits](https://www.conventionalcommits.org) title.
- Run `swift build -c release` and `ore selftest` before opening a pull request; renderer changes should include a rendered frame.
- Do not commit anything copied from the closed-source HeyClicky app, full-desktop screenshots or recordings, or API keys.
- Architecture rules live in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Keep dependencies pointing downward.

## Documentation

[Architecture](docs/ARCHITECTURE.md) · [Voice sync design](docs/voice-sync-design.md) · [Product behaviour](docs/product-behavior.md) ·
[Studio rendering](docs/studio-rendering.md) · [Spatial context](docs/spatial-integration.md) · [Guide cursor notes](docs/guide-cursor-notes.md) ·
[Model providers](docs/providers.md) · [Gemini Live](docs/gemini-live.md) · [Sound effects](docs/sound-effects.md) · [Evaluation](docs/evaluation.md) ·
[Animation constants](docs/animation)

## Credits and licensing

ORE is an independent project inspired by [HeyClicky](https://www.heyclicky.com). Fonts are Patrick Hand and Barlow (SIL OFL).
Sound effects were generated with ElevenLabs. Three small SVGs from heyclicky.com are used with the repository owner's authorization.
See [NOTICE](NOTICE).

**License:** none chosen yet. Until a `LICENSE` file is added, all rights are reserved.

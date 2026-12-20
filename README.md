<div align="center">

# ORE

### Ask your Mac a question. It answers out loud and draws the answer on your screen.

<img src="docs/images/readme/hero.png" alt="ORE answering 'How does respiration take place?' with a chest cut open: windpipe, bronchi, both lungs, alveoli and the diaphragm, each labelled by hand" width="900">

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)](#run-it)
[![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)](#run-it)
[![Metal](https://img.shields.io/badge/renderer-Metal-3d7cff)](#how-it-works)
[![Self-checks](https://img.shields.io/badge/self--checks-952%20passing-brightgreen)](#how-we-check-it)

[What it does](#what-it-does) · [How it works](#how-it-works) · [Run it](#run-it) · [How we check it](#how-we-check-it) · [Status](#status)

[Launch film (27 s)](docs/media/ore-launch.mp4)

</div>

---

Hold a key and ask, for example *"how does respiration take place?"*. ORE decides how to answer: in words, by pointing at
something on your screen, with a 3D model, or with a flat sketch. While it talks, a small guide cursor flies to each part as
it appears and writes its label. Every model is generated live from your question; there is no library of pre-built models.

ORE is a native macOS app in Swift with its own Metal renderer. No web view, no Electron.

## What it does

### Opens things up to show how they work

Ask how a body, a plant, a cell or a machine works and ORE builds it cut open toward you: one clean section through the
outer wall, painted as a lighter, finely hatched face, with the real parts inside in their true places. The process runs while
it talks: air flows down the windpipe, the lungs swell, the diaphragm moves.

<img src="docs/images/readme/dissected.png" alt="Four dissected answers: a heart with its chambers and vessels, an opened torso with the digestive tract, a sectioned cell with its organelles, and a leaf with chloroplasts, veins and stomata" width="900">

A teaching answer is a short sequence: each sentence adds the parts it talks about, and the model is built up in front of you.

<img src="docs/images/readme/explain-timeline.png" alt="Four moments of the respiration answer: the opened chest, the windpipe and lungs, the bronchi branching, the alveoli, each with the sentence spoken at that moment" width="900">

### Machines that actually run

Mechanisms are solved every frame, so the parts move together the way the real thing does:

- **Linkages.** A piston marked as a slider is pushed by a rod joined to a spinning crank pin; the renderer works out where the
  piston must be so the rod never stretches (a crank-slider, solved exactly at every angle).
- **Gear trains and belts.** Only the first gear is driven. Each meshed gear turns the other way at the tooth ratio, phased so its
  teeth sit in the gaps of its neighbour; a belt or chain keeps the direction at the ratio of the radii. Anything riding on a gear
  turns with it.

<img src="docs/images/readme/motion.png" alt="An engine at two moments, the piston low then high as the rod swings on the crank pin; and a three-gear train at two moments, each gear's mark turning the opposite way to its neighbour" width="900">

### Builds real objects, accurately

The model describes every object from scratch in real proportions. The renderer then takes care of what language models get
wrong when they have to work out coordinates in their head:

- **Mirror.** One leg with `"mirror":["x","z"]` becomes four exactly placed legs; wings, wheels, arms and handles come in true pairs.
- **Named joints.** A rod, strut, spoke or frame tube can run `"from":"pistonPin","to":"crankPin"` (or to a face, or with an
  offset), so it meets its joints instead of floating beside them.
- **Smooth, rounded shapes.** Every box, cylinder and outline gets rounded edges; round parts use 96 segments; organic forms
  (`ovoid`, `cushion`, `blade`, a tapered `sweep`, soft `blob` masses) have no facets.
- **The right view.** Long things (a bicycle, a car, a train) are shown from the side and sway gently instead of turning nose-on.

<img src="docs/images/readme/models-grid.png" alt="Generated models: a slatted wooden chair, a red bicycle seen from the side, a blue desk lamp with jointed arms, and the Statue of Liberty on its pedestal" width="900">

### Picks the right kind of answer

A fast decision model, [Sarvam Prism](https://www.sarvam.ai/blogs/sarvam-prism), reads the question before the drawing model
does (about 75 ms). It decides four things in one call, and only answers it is sure of (probability 0.75 or more) are used:

| Decision | For example |
|---|---|
| **Medium:** talk, point, 3D model, sketch or info card | "what is a four-stroke engine" is a 3D model; "draw a flowchart for login" is a sketch; "where do I click to share this?" points at the real button |
| **Teach or quick answer** | "how does digestion work" is taught step by step; "convert 5 km to miles" is one sentence |
| **Inside or outside** | "how does the heart pump blood" is opened up; "show a wine glass" is not |
| **Simple or detailed** | a mug is drawn at once; an engine gets the model's thinking first |

In a test of 25 mixed questions it got teach-or-quick right on all 25 and inside-or-outside right on 22, declining to choose on
the other 3. Prism runs in front of every provider.

<img src="docs/images/readme/sketch.png" alt="A hand-drawn login flowchart on a blue desktop, every word centred in its box" width="700">

### Stays readable on any screen

Models float on your screen with no card behind them, softly lit with a contact shadow, and go over the calmest part of the
screen, away from text. Labels are handwritten, sit level with their part on a short leader, and avoid crossing the model:
a ring is named at its rim, parts in a row stack without crossing leaders, and a part on the middle line goes to the nearer side.

<img src="docs/images/readme/backgrounds.png" alt="The same desk lamp on a dark, a mid-grey and a light screen" width="900">

<img src="docs/images/readme/labels.png" alt="Label placement: a bicycle tyre labelled at its rim, and three gears in a row whose labels stack without crossing" width="900">

### Picture first, then voice, without pauses

Each sentence waits until its drawing has landed, so you always see what is being talked about. When the model writes the
answer more slowly than it is spoken, the first sentence waits (its drawing already showing) until the rest of the answer will
arrive in time, so the voice does not stop between sentences; it never waits more than 6 seconds. A watchdog restarts the audio
if macOS stops it mid-sentence.

### A guide that does the drawing

The blue guide cursor animates while ORE thinks, flies to each part as it appears, follows each label's leader and sits at the pen
tip while the label writes itself, then retracts. It is its own overlay: your real pointer is never moved.

## How it works

<img src="docs/images/readme/pipeline.png" alt="Voice, speech to text, Sarvam Prism, the drawing model, streamed beats, Metal renderer and guide, ElevenLabs voice" width="900">

1. **Listen.** Hold the shortcut and speak; ElevenLabs transcribes it.
2. **Decide.** Sarvam Prism picks the medium, teach or quick, inside or outside, and how much thinking the subject needs.
3. **Answer.** The drawing model (DeepSeek V4.1 Flash on Sarvam by default, or GPT-6.3 Astra through Codex) gets the question
   and, if you allow it, a screenshot. It streams the answer as *beats*: one spoken sentence plus the marks that go with it
   (3D parts, sketch strokes, labels, pointers).
4. **Build.** The scene builder mirrors pairs, resolves named joints, and records linkages and gear drives.
5. **Draw.** The Metal renderer builds the 3D stage, solves the mechanisms every frame, places the labels and moves the guide.
6. **Speak.** ElevenLabs speaks each sentence once its drawing is on screen.

With **Send screenshots** on in Settings, ORE captures the display while it thinks (ORE's own windows excluded) so the model
sees what you are working on; capture stops when the answer ends, is dismissed, or sharing is turned off. A screenshot adds to
the time before the first drawing.

<details>
<summary>What the model writes (one beat)</summary>

```json
{"say": "The crank turns and the rod drives the piston up and down.",
 "marks": [{"do": "stage3d", "stageID": "e1", "parts": [
   {"kind": "cyl", "name": "crankshaft", "r": 0.12, "h": 1.4, "axis": "z",
    "loop": [{"type": "spin", "axis": [0, 0, 1], "period": 1.5}]},
   {"kind": "cyl", "name": "web", "pos": [0, 0, 0.22], "r": 0.62, "h": 0.1, "axis": "z", "parent": "crankshaft", "mirror": "z"},
   {"kind": "cyl", "name": "crankPin", "pos": [0, 0.42, 0], "r": 0.09, "h": 0.5, "axis": "z", "parent": "crankshaft"},
   {"kind": "cyl", "name": "piston", "pos": [0, 2, 0], "r": 0.5, "h": 0.6, "slide": "y"},
   {"kind": "cyl", "name": "pistonPin", "pos": [0, 1.9, 0], "r": 0.07, "h": 0.7, "axis": "z", "parent": "piston"},
   {"kind": "cyl", "name": "rod", "from": "pistonPin", "to": "crankPin", "r": 0.08}]}]}
```

The renderer spins the crankshaft, mirrors the crank web, slides the piston and keeps the rod on both pins.
</details>

| Module | Role |
|---|---|
| `OREAgent` | Prompt, providers (Sarvam, Codex, Gemini, opencode), Prism router, streaming beat parser |
| `OREScene` | Scene model and builder: mirror, named joints, linkages, gear drives, label and placement rules |
| `ORERender` | Metal renderer: 3D stage and its shapes, sections, shadows, mechanisms; ink and paper; labels |
| `ORECursor` | The guide cursor |
| `OREVoice` | ElevenLabs speech and gapless playback |
| `ORESpatial` | Screen capture and the hover gesture |
| `OREApp` | The menu-bar app |
| `ore` | Command-line tool and self-checks |

## Run it

**You need:** macOS 14 or later, Swift 5.9 (Command Line Tools are enough), an [ElevenLabs](https://elevenlabs.io) key and a
[Sarvam](https://www.sarvam.ai) key. For GPT-6.3 Astra, the Codex CLI signed in to your account.

```sh
swift build -c release
.build/release/ore selftest                              # offline checks, no network

ORE_VOICE=elevenlabs .build/release/ore assistant        # menu-bar app: hold Control+Option+Space and ask
.build/release/ore ask "How does respiration take place?"   # the whole chain from the terminal

# GPT-6.3 Astra through Codex, low reasoning, fast tier
ORE_PROVIDER=codex ORE_CODEX_MODEL=gpt-6.3-astra ORE_CODEX_EFFORT=low ORE_CODEX_SERVICE_TIER=fast \
  ORE_VOICE=elevenlabs .build/release/ore assistant
```

Keys go in **Settings** (menu bar) or in the environment (`SARVAM_API_KEY`, `ELEVENLABS_API_KEY`, `ELEVENLABS_VOICE_ID`). They stay
on your Mac and are never committed. Screenshots go to the model only when *Send screenshots* is on in Settings.

| Keys | Action |
|---|---|
| `Control` `Option` `Space` (hold) | Talk |
| `Control` `Option` (hold) | Talk and mark a spot by hovering |
| `Escape` | Stop the answer and clear the screen |

<details>
<summary>Switches</summary>

| Variable | Default | Effect |
|---|---|---|
| `ORE_PROVIDER` | `sarvam` | `sarvam`, `codex`, `gemini`, `opencode` |
| `ORE_SARVAM_MODEL` | `deepseekv4.1-flash-1017` | the Sarvam model for drawings |
| `ORE_SARVAM_REASONING` | `low` | thinking level for detailed drawings: `none`, `low`, `medium`, `high` |
| `ORE_CODEX_MODEL` | `gpt-6.2-sol` | the Codex model, for example `gpt-6.3-astra` |
| `ORE_CODEX_EFFORT` | per question | reasoning effort for every Codex answer: `low`, `medium`, `high` |
| `ORE_CODEX_SERVICE_TIER` | account default | `fast` for the faster tier |
| `ORE_PRISM` | on | `0` turns the Prism router off |
| `ORE_NO_REFERENCES` | unset | set to skip the Wikipedia photo and summary lookup |

More in [docs/setup.md](docs/setup.md).
</details>

## How we check it

- **952 offline self-checks** (`ore selftest`): parsing, geometry and every shape kind, mirroring, named joints, the crank-slider
  at every angle, gear meshing and belts, label layout, placement, Prism routing, the voice lead and gate, the guide cursor,
  prompts (and that the instructions stay under 16 KB).
- **Every visual change is looked at** in offscreen renders (`ore snapshot-agent`) of real model answers before it is merged.
  All images in this README are those renders.
- **Live runs, measured on one Mac (single runs, so expect variation):**

  | Question | First drawing |
  |---|---|
  | "What is a coffee mug?" (Sarvam) | about 1 s |
  | "How does a gear train work?" (Astra, low) | about 9 s |
  | "Can you draw the Statue of Liberty in 3D?" (Astra, low) | about 12 s; about 31 s with a screenshot attached |
  | "How does respiration take place?" (Astra, low) | about 9 to 12 s |

## Status

Working: the voice loop, Prism routing for every provider, dissected views, running linkages and gear trains, mirrored and
jointed models, smooth shapes, soft shadows, sketches, pointing, labels, the guide cursor, picture-first voice without pauses.

Still rough:
- Organs and devices are simplified: lobes are plain, exchange sites are spheres, and low reasoning gives fewer parts.
- A screenshot roughly doubles the time to the first drawing.
- Flat boards (an Arduino) are sometimes drawn standing up instead of lying flat.
- Only crank-sliders, gears and belts are solved as mechanisms; levers and cams still use simple loops.
- The model instructions are at their 16 KB budget, so new teaching needs older text trimmed first.
- Sketches cannot be filled yet, so portraits are line drawings.

## Credits

Fonts: Patrick Hand and Barlow (SIL OFL). Voice and sound effects by
ElevenLabs. Models: DeepSeek V4.1 Flash and Sarvam Prism on [Sarvam](https://www.sarvam.com)

**License:** none chosen yet; all rights reserved until a `LICENSE` file is added.

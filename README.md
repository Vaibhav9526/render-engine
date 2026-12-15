<div align="center">

# ORE

### Ask your Mac a question. It answers out loud and draws the answer on your screen.

[<img src="docs/media/ore-launch-poster.png" alt="Play the launch film: ORE labels a working 3D fan over a dark workspace" width="900">](docs/media/ore-launch.mp4)

[Watch the 27-second launch film](docs/media/ore-launch.mp4) · [Silent loop](docs/media/ore-launch-loop.mp4)

<sub>First cut. The demo scenes are written for the film and drawn by ORE's real renderer and guide cursor; a cut made from live answers will replace it.</sub>

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)](#run-it)
[![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)](#run-it)
[![Metal](https://img.shields.io/badge/renderer-Metal-3d7cff)](#how-it-works)
[![Self-checks](https://img.shields.io/badge/self--checks-891%20passing-brightgreen)](#how-we-check-it)

[What it does](#what-it-does) · [How it works](#how-it-works) · [Run it](#run-it) · [How we check it](#how-we-check-it) · [Status](#status)

</div>

---

Hold a key and ask, for example *"what is a gyratory crusher?"*. ORE decides how to answer: in words, by pointing at something on
your screen, with a 3D model, or with a flat sketch. While it talks, a small guide cursor flies to each part as it appears and
writes its label. Every model is generated live from the question; there is no library of pre-built models.

ORE is a native macOS app in Swift with its own Metal renderer. No web view, no Electron.

## What it does

### Explains things the way a teacher would

<img src="docs/images/readme/hero.png" alt="ORE explaining a gyratory crusher with a labeled 3D cutaway" width="900">

Ask *what is*, *how does* or *explain*, and ORE answers in five short sentences: what it is, where things go in, the motion that
does the work, an everyday comparison, and what comes out. The whole model appears with the first sentence, cut open when the
action is inside, with its working parts moving. It labels at most three parts.

<img src="docs/images/readme/explain-timeline.png" alt="Four moments of the gyratory crusher answer, each with its spoken sentence" width="900">

### Builds real objects, not templates

The model describes every object from scratch, in real proportions: lathe profiles for round bodies, extruded outlines for flat
ones, cutaways for insides. The renderer turns those profiles into smooth curves and keeps real corners sharp.

<img src="docs/images/readme/models-grid.png" alt="Generated models: a four-stroke engine, an Arduino Uno, a wine glass and a chair" width="900">

### Picks the right kind of picture

A fast decision model, [Sarvam Prism](https://www.sarvam.ai/blogs/sarvam-prism), reads the question first (about 70 ms) and
chooses the medium:

| Asked | ORE answers with |
|---|---|
| "draw an Arduino Uno", "what is a four-stroke engine", "show me a violin" | a 3D model (physical things stay 3D, even when you say *draw*) |
| "draw a flowchart for login", "explain TCP vs UDP", "draw Obama" | a flat sketch |
| "where do I click to share this?" | pointing at the real button on your screen |
| "specs of the Pixel 9?" | an info card |
| "hey, how's it going?" | words only |

It also tells the drawing model whether the subject is simple (drawn at once, without thinking) or detailed (it thinks first).
When Prism is unsure, the drawing model chooses.

<img src="docs/images/readme/sketch.png" alt="A hand-drawn login flowchart on a blue desktop, every word centred in its box" width="700">

### Stays readable on any screen

Models float on your screen with no card behind them. Only when a grey, white or black model would blend into what is behind it
does a white card appear. Models go over the calmest part of the screen, away from text. Labels are handwritten, sit level with
their part on a short leader, and carry a hair-thin outline in the opposite tone.

<img src="docs/images/readme/backgrounds.png" alt="The same engine on a dark, a light and a mid-grey screen" width="900">

<img src="docs/images/readme/labels.png" alt="Close-up of labels: handwritten text, a short leader and a hollow ring on the part" width="700">

### Picture first, then voice

Each sentence waits until its drawing has landed, so you always see what is being talked about. A watchdog restarts the audio if
macOS stops it mid-sentence (for example when the output device changes).

### A guide that does the drawing

The blue guide cursor animates while ORE thinks, flies to each part as it appears, follows each label's leader and sits at the pen
tip while the label writes itself, then retracts once everything is done. It is its own overlay: your real pointer is never moved.

## How it works

<img src="docs/images/readme/pipeline.png" alt="Voice, speech to text, Sarvam Prism, DeepSeek V4.1 Flash, streamed beats, Metal renderer and guide, ElevenLabs voice" width="900">

1. **Listen.** Hold the shortcut and speak; ElevenLabs transcribes it.
2. **Decide.** Sarvam Prism picks the medium and whether the subject needs thinking.
3. **Answer.** DeepSeek V4.1 Flash on Sarvam gets the question and, if you allow it, a screenshot. It streams the answer as
   *beats*: one spoken sentence plus the marks that go with it (3D parts, sketch strokes, labels, pointers).
4. **Draw.** The Metal renderer builds the 3D stage and the ink, places the labels and moves the guide cursor.
5. **Speak.** ElevenLabs speaks each sentence once its drawing is on screen.

During a Sarvam 3D answer, ORE checks the latest model preview at most once every two seconds, one request at a time.
With **Send screenshots to Sarvam** on, continuous capture starts during Thinking, before the first model appears.
ScreenCaptureKit samples the drawing display at up to four frames per second, excluding ORE windows and audio.
The initial request uses the latest available frame unless the original frame is needed for a pointer or text match.
Each 3D check receives only the latest frame. Capture stops when sharing is disabled or the answer ends or is dismissed.
Longer answers can use more API tokens.

| Module | Role |
|---|---|
| `OREAgent` | Prompt, providers (Sarvam, Codex, Gemini, opencode), Prism router, streaming beat parser |
| `OREScene` | Scene model, stage builder, label and placement rules |
| `ORERender` | Metal renderer: 3D stage, ink and paper, labels |
| `ORECursor` | The guide cursor |
| `OREVoice` | ElevenLabs speech and gapless playback |
| `ORESpatial` | Screen capture and the hover gesture |
| `OREApp` | The menu-bar app |
| `ore` | Command-line tool and self-checks |

## Run it

**You need:** macOS 14 or later, Swift 5.9 (Command Line Tools are enough), an [ElevenLabs](https://elevenlabs.io) key and a
[Sarvam](https://www.sarvam.ai) key.

```sh
swift build -c release
.build/release/ore selftest                              # offline checks, no network

ORE_VOICE=elevenlabs .build/release/ore assistant        # menu-bar app: hold Control+Option+Space and ask
.build/release/ore ask "What is a four-stroke engine?"   # the whole chain from the terminal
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
| `ORE_PRISM` | on | `0` turns the Prism router off |
| `ORE_NO_REFERENCES` | unset | set to skip the Wikipedia photo and summary lookup |

More in [docs/setup.md](docs/setup.md).
</details>

## How we check it

- **891 offline self-checks** (`ore selftest`): parsing, geometry, label layout, placement, Prism routing, voice gating, the guide
  cursor, prompts.
- **Live runs, measured on one Mac (single runs, so expect variation):**

  | Question | First drawing |
  |---|---|
  | "What is a four-stroke engine?" | 11 to 20 s (the model thinks first) |
  | "Can you tell me what is a gyratory crusher?" | about 19 s |
  | "Draw an Arduino Uno board" | about 11 s |
  | "Draw a flowchart for login" | about 10 s |
  | Simple objects (a mug, a ball) | 2 to 3 s (no thinking) |

  In the same runs each drawing landed about 0.15 s before its sentence started.
- **Every visual change is looked at** in offscreen renders (`ore snapshot-agent`) and live captures before it is merged.

## Status

Working: the full voice loop, the Prism router, explain mode, live-generated 3D models, sketches, pointing, labels, the guide
cursor, picture-first voice.

Still rough:
- Some models are simple or get a part wrong (an engine's crankshaft drawn as a gear).
- Detailed answers can take up to about 20 s before the first drawing.
- Sketches cannot be filled yet, so portraits are line drawings.

## Credits

Fonts: Patrick Hand and Barlow (SIL OFL). Voice and sound effects by
ElevenLabs. Models: DeepSeek V4.1 Flash and Sarvam Prism on [Sarvam](https://www.sarvam.com)

**License:** none chosen yet; all rights reserved until a `LICENSE` file is added.

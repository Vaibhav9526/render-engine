<div align="center">

# ORE

**A voice buddy for your Mac that talks, points at your screen, underlines what matters, and sketches ideas on the screen, with a lit 3D model and handwritten labels when a picture teaches better.**

Hold a key, ask out loud, and it answers in a cheerful voice while a blue cursor flies to the spot and the drawing writes itself in time with the words. Press `Escape` and the drawing peels away like a sticky note.

<img src="docs/images/notch-states.png" alt="The notch pill growing out of the notch and changing from Listening to Thinking" width="720">

<sub>The notch pill: it grows from the notch, then crossfades Listening (teal) → Thinking (purple) → Speaking (orange).</sub>

</div>

> **Status: working prototype.** The pieces below are built and tested headless (698 checks), and the whole chain was run
> end to end from a typed question. Some real-desktop paths (typing into other apps, the live overlay's motion, hotkeys
> on every Mac) have **not** been verified by a person yet. See [What is verified](#what-is-verified-and-what-is-not).

## What it does

- 🎙️ **Hold to talk.** `Control` + `Option` + `Space` (no permission needed), or the bare `Control` + `Option` chord once Input Monitoring is granted. Or use the menu-bar item.
- 🗣️ **Talks by default.** Most answers are just speech. It points when you ask about something on screen, and shows a card only when a picture explains better.
- 🧊 **3D when it helps.** The model's parts become a lit 3D scene on a white card sized to the model. Handwritten labels are written in letter by letter with a thin leader line, stay put as the model turns, and fade when their part is hidden. The model turns slowly on a turntable; cutaways gently sway.
- ✏️ **Pen-drawn cards.** Felt-pen strokes, paper cards, handwriting, and a contrast halo so ink stays readable on any backdrop.
- 🔵 **A guiding cursor.** A small blue triangle (amber on dark) that listens (ticks), thinks (dots), and flies to a target as a stretchy blob that merges back into the triangle. A glossy name pill appears beside it when it points at something named, placed so it never covers the target or text. It arrives *before* each mark draws.
- 🖍️ **Marks that draw themselves.** A capsule around a word, a snug underline, a dashed ring or box, and a tag that pops in, each drawn on over a fraction of a second.
- 👆 **Hold and hover.** Keep the keys down and rest on, circle, or scribble across something: a salmon trail follows your pointer and the question carries that spot (a crop of it, plus the real button or field under it if Accessibility is allowed).
- 🧰 **A library of 26 real-world objects.** The model can pick an authored 3D assembly by name, tune its parameters, and label its parts. The library covers machines, anatomy, cells, and astronomy, including the [ten newest assemblies](docs/images/assemblies-extra.png). Other objects are built from parts using generators such as revolved profiles, radial copies, and cutaways.
- ⌨️ **Dictation.** Hold `Control` + `Fn` (or `Control` + `Option` + `D`), speak, and it is typed into the focused field: streamed, with digits for numbers, safe insertion, and learned corrections. Double-tap for hands-free.
- 🎯 **Highlights that hug the text.** Underlines, outlines and tags snap onto the real words on screen.
- 🔌 **Pluggable model.** Codex is the default; an opencode route (for example `deepseek-v4.1-flash-free`) and a bake-off command compare models. See `docs/providers.md`.
- 🧠 **Remembers the conversation**, and offers three next-step pills after an answer.
- ⎋ **Escape stops everything.** Speech, drawing, cursor, captions and the notch all clear.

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
<td><img src="docs/images/spatial-trail.png" alt="Salmon marker trail with five red ticks"><br><sub>The hold-and-hover trail</sub></td>
</tr>
</table>

<sub>All images are renders from ORE's own offscreen renderer, not screenshots of a desktop.</sub>

## How it works

```mermaid
flowchart LR
    K[Hold keys] --> M[Microphone] --> STT[ElevenLabs speech to text]
    K --> S[Spatial context<br/>trail · crop · element]
    STT --> A[Codex agent<br/>say first, then marks]
    S --> A
    A -->|say| Q[SayQueue] --> TTS[ElevenLabs streaming voice] --> P[Gapless player]
    A -->|marks| L[LiveInk + LinePlanner]
    P -->|audio clock| L
    L --> R[Metal: ink · paper · 3D stage]
    L --> C[Blue pen cursor]
    P --> N[Notch · captions]
```

The design rules behind the timing are in [`docs/voice-sync-design.md`](docs/voice-sync-design.md):

1. **One clock.** The audio's played-back position drives marks, cursor and captions. No timers for sync.
2. **Speak early.** The model writes each beat's sentence *first*; speech starts before its marks have streamed.
3. **Back to back.** Sentences are synthesized in parallel, streamed chunk by chunk, and played on one audio node with no gaps.
4. **No word pinning.** Marks are spread across a sentence at a measured pace (0.8 to 1.4), never tied to "word N", which models count badly.

## Quick start

**Requirements:** macOS 14+, Swift 5.9+ (Command Line Tools are enough, no Xcode), the [Codex CLI](https://github.com/openai/codex) signed in, and an [ElevenLabs](https://elevenlabs.io) API key.

```sh
swift build -c release

# Option A: use the key from your environment (no Keychain prompts)
export ELEVENLABS_API_KEY=...        # your own key
.build/release/ore assistant         # a menu-bar app; hold Control+Option+Space and ask

# Option B: no microphone, a typed question through the whole chain
.build/release/ore ask "How does a lever work? Draw it."
```

**Gemini instead of Codex (optional):** `export GEMINI_API_KEY=...` (or paste it under Settings, saved in the Keychain, with a Test button), then `ORE_PROVIDER=gemini .build/release/ore assistant`. Default model `gemini-4-hydrogen`; `ORE_GEMINI_MODEL=pro` selects `gemini-4-carbon`. Free-tier warning: Google may use free-tier prompts, screenshots included, to improve its products, and ORE cannot tell your tier, so **Send screenshots to Gemini** is OFF by default. Turn it on only with a paid key. Details: [docs/providers.md](docs/providers.md).

Open **Settings…** in the menu bar to save the key in the Keychain and pick a voice. macOS asks for the login password when a program it does not recognise reads a Keychain item, and every rebuilt development binary is such a program: the environment variable avoids that.

**Gemini Live voice (experimental):** enable it in Settings or use `ORE_VOICE=gemini-live .build/release/ore assistant` with a Gemini API key. Gemini streams its own voice and calls ORE's drawing tool as it speaks. [Gemini Live setup and limits](docs/gemini-live.md).

**Cursor color** in Settings offers Auto (amber or blue depending on the backdrop), Blue, Red, Yellow, and Green.

| Keys | Does |
|---|---|
| `Control` `Option` `Space` (hold) | Talk. Works with no permission. |
| `Control` `Option` (hold) | Talk, once **Input Monitoring** is granted. Also paints the hover trail. |
| `Escape` | Stop the answer and clear the screen (active only while a response is). |

## Commands

| Command | What it does |
|---|---|
| `ore assistant` | The menu-bar app |
| `ore ask "…"` | Question → model → voice → live drawing, no microphone |
| `ore selftest` · `selftest-audio` | Headless checks (698 + 11) |
| `ore voice-live [--play]` | Streams four live sentences and measures gaps (spends a few credits) |
| `ore snapshot2d` · `snapshot3d` · `snapshot-agent` | Offscreen renders to PNG; `snapshot-agent` takes the model's own JSON Lines |
| `ore bench-live` | Draws live frames headlessly and reports encode time |
| `ore notch-preview` · `notch-frames` · `pen-preview` · `spatial-preview` | Renders of the UI pieces |
| `ore anim-frames <directory>` | Label write-on, turntable and card entry frame strips |
| `ore anim-cursor-frames <directory>` | Gooey cursor flight, mark draw-ons and pill drops |
| `ore cursor-frames <directory>` | 18 companion cursor frames on synthetic dark and light backdrops |
| `ore pill-frames <directory>` | Name pill arrival, departure and all four fixed colors on synthetic dark and light backdrops |
| `ore spatial-live` · `spatial-check` | Try hold-and-hover on a real screen |

## Modules

One module per concern; dependencies point down only ([`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)).

| Module | Owns |
|---|---|
| `OREScene` | Marks, beats, timeline, `LinePlanner`, `PenPath`, `StageBuilder`; no UI, no Metal |
| `ORERender` | Metal ink, paper cards, 3D studio (shadows, AO, outlines), live compositor and overlay window |
| `OREVoice` | ElevenLabs streaming TTS/STT, chunk parser, gapless player, device-change rebuild |
| `OREAgent` | Codex app-server session, say-first beat parser, validator and repairs, answer-mode prompt |
| `ORECursor` | Guide cursor (triangle, ghost, ticks, dots, gooey flight), name pill, colors, spring follower |
| `ORESpatial` | Pointer trail, gesture classes, screenshot crop, Accessibility element and context |
| `OREApp` | Menu bar, notch, settings, onboarding, hotkeys, wiring |

## What is verified, and what is not

**Verified** (headless, or measured against the real services on one Mac):

- 698 self-checks plus 11 audio checks pass: timing, parsing, validation, geometry, hotkey registration, spatial gestures, dictation, snapping, labels, generators, assemblies, prompts.
- Streaming voice with a real key: first sound about 0.3 s after the requests, about 50 ms of silence over four sentences, every word event reported.
- The whole chain from a typed question: model → speech → live drawing, with the sentence ready before its first mark in every beat. The model's own first output (about 5 s) is the main delay.
- Live frames encode in well under a millisecond on the main thread; the 3D pass is synchronised on the GPU, not by waiting.

**Not verified by a person yet:** the microphone and `Control`+`Option` loop on a real desktop, hold-and-hover on real apps and multiple displays, how the drawing looks live next to real content, Bluetooth output changes, and the audible mix of the sound effects.

**Known gaps:** many animation timings are our own choices where the real product's values are not recoverable (each constant is marked observed or chosen in [`docs/animation`](docs/animation)); dragging the 3D model with the mouse and ambient motion (particles, flowing lava, ripples) are in progress; objects outside the 26 authored assemblies are built from generic parts and look less accurate; answers need the Codex account to have usage available.

## Evaluation

`ore eval` scores each provider (Codex, OpenCode, Gemini) on a held-out suite of 10 objects the project has never shown a model,
with documented metrics (part coverage, proportions, label truth, narration and voice alignment, hallucination), a 3-angle contact
sheet per run for a visual judge, per-provider profiles, gold exemplars and failure-driven rules. Models are not fine-tuned; the
loop only changes the prompt and repairs references. The scripted `fake` provider proves the metrics. Nothing is claimed about a
real provider until it has been run. See [docs/evaluation.md](docs/evaluation.md).

## Docs

[Architecture](docs/ARCHITECTURE.md) · [Voice sync design](docs/voice-sync-design.md) · [Product behaviour](docs/product-behavior.md) · [What the real product does (from a screen recording)](docs/reference-recording-notes.md) · [Spatial context integration](docs/spatial-integration.md) · [Guide cursor notes](docs/guide-cursor-notes.md) · [Model providers](docs/providers.md) · [3D label and cursor animation constants](docs/animation)

## Credits and licensing

ORE is an independent project inspired by [HeyClicky](https://www.heyclicky.com). Fonts are Patrick Hand and Barlow (SIL OFL). Sound effects were generated with ElevenLabs. Three small SVGs from heyclicky.com are used with the repository owner's authorization. Details in [`NOTICE`](NOTICE).

**License:** none chosen yet. Until the owner adds a `LICENSE` file, all rights are reserved.

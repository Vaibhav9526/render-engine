<div align="center">

# ORE

**A voice buddy for your Mac that talks, points at your screen, and shows you ideas on little cards, with a 3D model when a picture teaches better.**

Hold a key, ask out loud, and it answers in a cheerful voice while a blue cursor guides your eye.

<img src="docs/images/notch-states.png" alt="The notch pill growing out of the notch and changing from Listening to Thinking" width="720">

<sub>The notch pill: it grows from the notch, then crossfades Listening (teal) → Thinking (purple) → Speaking (orange).</sub>

</div>

> **Status: working prototype.** The pieces below are built and tested headless (569 checks), and the whole chain was run
> end to end from a typed question. The microphone and hotkey loop, and how it feels on a real desktop, have **not**
> been verified by a person yet. See [What is verified](#what-is-verified-and-what-is-not).

## What it does

- 🎙️ **Hold to talk.** `Control` + `Option` + `Space` (no permission needed), or the bare `Control` + `Option` chord once Input Monitoring is granted. Or use the menu-bar item.
- 🗣️ **Talks by default.** Most answers are just speech. It points when you ask about something on screen, and shows a card only when a picture explains better.
- 🧊 **3D when it helps.** The model's parts become a lit 3D scene on a white sheet sized to the model, with numbered labels and leader lines.
- ✏️ **Pen-drawn cards.** Felt-pen strokes, paper cards, handwriting, and a contrast halo so ink stays readable on any backdrop.
- 🔵 **A guiding cursor.** A small blue triangle with a ghost behind it follows the pen from mark to mark.
- 👆 **Hold and hover.** Keep the keys down and rest on, circle, or scribble across something: a salmon trail follows your pointer and the question carries that spot (a crop of it, plus the real button or field under it if Accessibility is allowed).
- 🧰 **A library of real-world objects.** The model can pick an authored 3D assembly by name and tune it: turbofan, piston engine, gear train, lever, pulley, wind turbine, electric motor, hydraulic jack, solar system, atom, DNA helix, heart, animal cell, circuit, volcano, Earth's layers. Anything else is built from parts (revolved profiles, radial copies, cutaways) with real proportions.
- ⌨️ **Dictation.** Hold `Control` + `Fn` (or `Control` + `Option` + `D`), speak, and it is typed into the focused field: streamed, with digits for numbers, safe insertion, and learned corrections. Double-tap for hands-free.
- 🎯 **Highlights that hug the text.** Underlines, outlines and tags snap onto the real words on screen.
- 🔌 **Pluggable model.** Codex is the default; an opencode route (for example `deepseek-v4.1-flash-free`) and a bake-off command compare models. See `docs/providers.md`.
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

Open **Settings…** in the menu bar to save the key in the Keychain and pick a voice. macOS asks for the login password when a program it does not recognise reads a Keychain item, and every rebuilt development binary is such a program: the environment variable avoids that.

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
| `ore selftest` · `selftest-audio` | Headless checks (569 + 11) |
| `ore voice-live [--play]` | Streams four live sentences and measures gaps (spends a few credits) |
| `ore snapshot2d` · `snapshot3d` · `snapshot-agent` | Offscreen renders to PNG; `snapshot-agent` takes the model's own JSON Lines |
| `ore bench-live` | Draws live frames headlessly and reports encode time |
| `ore notch-preview` · `notch-frames` · `pen-preview` · `spatial-preview` | Renders of the UI pieces |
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
| `ORECursor` | Blue triangle pen cursor, spring follower, screen-point mapping |
| `ORESpatial` | Pointer trail, gesture classes, screenshot crop, Accessibility element and context |
| `OREApp` | Menu bar, notch, settings, onboarding, hotkeys, wiring |

## What is verified, and what is not

**Verified** (headless, or measured against the real services on one Mac):

- 569 self-checks plus 11 audio checks pass: timing, parsing, validation, geometry, hotkey registration, spatial gestures, dictation, snapping, labels, generators, assemblies, prompts.
- Streaming voice with a real key: first sound about 0.3 s after the requests, about 50 ms of silence over four sentences, every word event reported.
- The whole chain from a typed question: model → speech → live drawing, with the sentence ready before its first mark in every beat. The model's own first output (about 5 s) is the main delay.
- Live frames encode in well under a millisecond on the main thread; the 3D pass is synchronised on the GPU, not by waiting.

**Not verified by a person yet:** the microphone and `Control`+`Option` loop on a real desktop, hold-and-hover on real apps and multiple displays, how the drawing looks live next to real content, Bluetooth output changes, and the audible mix of the sound effects.

**Known gaps:** window-style cards with a rocking 3D model (the real product's look) are planned; labels are numbered chips, not handwriting; the notch is the observed shape but its audio-level glyphs are unseen live; part-by-part 3D motion on the voice is not wired; answers need the Codex account to have usage available.

## Docs

[Architecture](docs/ARCHITECTURE.md) · [Voice sync design](docs/voice-sync-design.md) · [Product behaviour](docs/product-behavior.md) · [What the real product does (from a screen recording)](docs/reference-recording-notes.md) · [Spatial context integration](docs/spatial-integration.md)

## Credits and licensing

ORE is an independent project inspired by [HeyClicky](https://www.heyclicky.com). Fonts are Patrick Hand and Barlow (SIL OFL). Sound effects were generated with ElevenLabs. Three small SVGs from heyclicky.com are used with the repository owner's authorization. Details in [`NOTICE`](NOTICE).

**License:** none chosen yet. Until the owner adds a `LICENSE` file, all rights are reserved.

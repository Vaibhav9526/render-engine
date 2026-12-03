# ORE: Overlay Render Engine

<img src="assets/brand/AppIcon.svg" width="96" align="right" alt="icon">

A voice assistant that answers by **drawing on your screen while it talks**: hand-sketched strokes, a guiding
cursor, and lit 3D models, all kept in step with the spoken words. Swift + Metal, macOS 14+.

ORE is an original implementation. The behaviour was studied from a reference app and written up in
[`docs/clicky-rendering-spec.md`](docs/clicky-rendering-spec.md). The project owner authorized use of the public HeyClicky
web marks. Their sources and native exports are listed in [asset provenance](assets/reference/PROVENANCE.md).

![A frame rendered by ORE on a dark background](docs/images/demo-dark.png)

## What it does

Hold **Control+Option**, ask a question out loud, let go.

1. Listening chime, microphone capture, and a screenshot of what you were looking at.
2. ElevenLabs speech-to-text turns your question into text.
3. A warm `codex app-server` (model `gpt-6.2-sol`) streams back the answer as one drawing beat per line.
4. The first beat is drawn and spoken **while the model is still writing the rest**.
5. Strokes land on the exact word being said; a pen cursor flies to each mark; captions highlight spoken words.

| Area | Included |
|---|---|
| Voice | ElevenLabs TTS with character timestamps (word-exact sync), ElevenLabs STT, local macOS voice fallback |
| Timing | Strokes are fitted into each spoken phrase (80 ms lead, 120 ms tail, slowdown capped at 1.4x) and re-fitted on every word |
| Paper | Cards with tinted headers and grid/dot/plain boards, wash fills, pencil grain, highlight swipe |
| Ink | GPU "time map" reveal (one uniform animates a stroke), felt-pen pressure and taper, bowed lines, contrast halos, ink that adapts to dark/light content under it, Patrick Hand lettering |
| Cursor | Flight gate (450 ms first hold, none under 110 units, `min(550 ms, 200 ms + d/2400)`), arc flight, rides the pen tip, soft follower dot |
| 3D | Lit stages with shadow map, half-resolution SSAO, ID-buffer outlines and picking, AgX tone mapping, procedural room lighting |
| UI | Transparent click-through overlay, caption pill, notch-style status pill, permissions onboarding, Settings window (key stored in the Keychain) |
| Sounds | Original synthesised listen / done / error chimes and pen scratch |
| Performance | Display-link frames rendered for the moment they are shown; identical frames are skipped (62% of frames on 2D answers) |

## Run it

    swift run -c release ore-demo assistant      # the full loop; first run walks through permissions and the key

The first run opens **Welcome** (microphone, screen recording, input monitoring) and then **Settings**, where you paste your
ElevenLabs key (**Paste** button or Cmd+V; saved in the macOS Keychain, never in a file). `ELEVENLABS_API_KEY` in the
environment overrides it. You also need the [Codex CLI](https://github.com/openai/codex) signed in.

Other commands:

    swift run ore-demo selftest                                   # scheduler, parser, keychain, notch, onboarding checks
    swift run ore-demo selftest-ui                                # real Cmd+V check in Settings (briefly uses the clipboard)
    swift run ore-demo selftest-audio                             # silent end-to-end playback check (engine start, events); no network
    swift run ore-demo diagnose-voice                             # test your ElevenLabs key and streaming voice end to end (you will hear it)
    swift run ore-demo snapshot Samples/demo.json 28 out/a.png "#fbf7ee"   # render one frame to PNG
    swift run ore-demo bench Samples/demo.json                    # CPU/GPU time per frame, frames skipped
    swift run -c release ore-demo run Samples/demo.json --silent  # play a scene file on the overlay
    swift run ore-demo ask "How does a lever work?" --dry         # stream a Codex answer with arrival times
    swift run ore-demo sounds                                     # hear every UI sound

Environment: `ORE_CODEX_MODEL` (default `gpt-6.2-sol`), `ORE_CODEX_EFFORT` (default `low`; `medium` is slower to the first beat),
`ELEVENLABS_VOICE_ID`, `ELEVENLABS_MODEL_ID` (default `eleven_flash_v2_5`), `ORE_STATS=1` (print drawn/skipped overlay frames).

## How it is built

| Path | Role |
|---|---|
| `Sources/ORE/Scene.swift`, `Geometry.swift` | JSON scene (beats of marks) and hand-drawn centrelines |
| `Sources/ORE/Timeline.swift`, `Director.swift` | Phrase-level scheduling, cursor flight gate, idle detection; speaks beats and feeds real audio events back in |
| `Sources/ORE/Renderer.swift`, `Shaders.swift`, `Studio/` | Metal: stroke time maps, text, cursor, halos, and the 3D studio passes |
| `Sources/ORE/Speech/` | `SpeechProvider`, ElevenLabs TTS/STT, system and silent voices |
| `Sources/ORE/Agent/` | Codex app-server client, streaming beat parser, prompt, scene validator |
| `Sources/ORE/Audio/`, `Input/`, `Screen/` | Synth sounds, mic capture, hold-to-talk, screenshot, backdrop luminance |
| `Sources/ORE/App/` | Assistant loop, live playback, overlay window, captions, notch, onboarding, Settings, Keychain |
| `Sources/ore-demo/` | CLI and the self-tests |

Why it feels smooth: each stroke is rasterised once into a map of *when the pen first touches each pixel*, so animating it
costs one number per frame. A drawn frame is about 0.2 to 0.5 ms of GPU time against an 8.3 ms budget at 120 Hz.

## Measured

| Question: "How does a four stroke engine work?" | First beat | Total |
|---|---|---|
| Wait for the whole scene (one-shot) | 24 s | 24 s |
| Streaming, `low` effort (default) | **5.1 s** | 19.5 s |

## Status

Working and tested without hardware: scheduling, parsing, rendering (offscreen snapshots), Keychain, paste, notch and
onboarding logic. **Needs a person at the machine:** microphone, global hotkey and screen-recording permissions, a live
ElevenLabs call, and how the sounds feel.

**ORE is not a full clone of the reference app.** It reproduces the drawing, voice, cursor, paper-card and 3D core. Pointing at
real UI elements, computer control, agents, lessons, saved drawings, integrations and the browser bridge are not built; see
[`docs/parity-audit.md`](docs/parity-audit.md) for the item-by-item list. 3D labels and motion marks are not ported yet
(PR #36 targets the old renderer). Known visual issue: a faint streak along the lower-left edge of the 3D ground shadow.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md): `feat/` `fix/` `perf/` `docs/` branches, Conventional Commits, one PR per change.

## Credits and licences

- Code: Apache-2.0 (see `LICENSE`).
- Fonts bundled from [google/fonts](https://github.com/google/fonts) under the SIL Open Font License: **Patrick Hand** and **Barlow**
  (licence files in `Sources/ORE/Resources/Fonts/`).
- App icon and mark: `assets/brand/` (rebuild with `assets/brand/make-icons.sh`).

# Parity audit: ORE versus the reference app

An honest account of what ORE reproduces and what it does not. Evidence is the reference app's own class and resource names
(static inspection only; the app was never run). **ORE is not a full clone.** It reproduces the drawing, voice, cursor and
3D core. The reference app is a much larger product (about 300 native view and service classes).

Legend: **Done** = implemented and tested here. **Partial** = a smaller or different version. **Missing** = not built.
**Out of scope** = deliberately not built (business or telemetry features).

## Core experience

| Capability | Status | Notes |
|---|---|---|
| Hand-drawn ink with taper, pressure, bowed lines | Done | Felt-pen model from the spec |
| GPU stroke reveal (one uniform animates a stroke) | Done | Time-map technique |
| Contrast halo and backdrop-adaptive ink | Partial | Halo is done. Adaptive ink is proven offscreen from a background colour and unit tests; it has not been seen with a live screenshot backdrop |
| Paper cards, grid/dot/plain boards, tinted headers | Done | Ported from the Codex branch. Card sizing: live answers fit a card only to content in the same beat; content added in later beats can spill outside |
| Wash fill, pencil grain, highlight swipe | Done | Inks follow the spec's filter contract; exact noise is not byte-identical |
| Handwriting font | Done | Patrick Hand and Barlow (OFL) |
| Voice synchronised to strokes | Partial | Phrase-level fitting plus word-exact ElevenLabs timestamps. Streams audio (starts on the first chunk), falls back audibly to the system voice with an on-screen notice, stalls for at most 8 s (watchdog) and flushes undrawn marks. Verified with a live `diagnose-voice` run on one machine; not yet measured for audible sync error, and the reference's realtime-websocket path is not replicated |
| Pointing without drawing | Partial | A `point` mark or numbered screenshot tag sends the guide to a target. The name streams in a trailing pill and the guide pulses once on arrival. Click progression is absent. |
| Guiding cursor flying to marks | Partial | The live companion follows the system pointer with a spring, flies along a cubic, and tracks the pen while it draws. The cursor body is drawn in AppKit. |
| 3D studio: shadows, SSAO, outlines, AgX | Partial | Codex-written, hand-merged. Known defects: shadows look detached from the parts, label leader lines cross the models, and there is no per-part contact shadow |
| 3D labels, motion marks, camera moves | Partial | Ported onto the studio renderer (poses, parenting, camera moves, leader labels). Leader routing does not avoid parts; stage fade-in is not implemented |
| Live captions | Addition | Not parity: the reference's own drawing code calls its subtitles "debug subtitles". ORE shows them as a feature |
| Notch-style status pill | Partial | Pill with listening/thinking/speaking; the reference app has notch tabs, a drive state and home space |
| Hold-to-talk, mic, screenshot, STT, TTS | Partial | Implemented and unit-tested; the full spoken loop has only been checked in pieces (a live voice stream and a silent playback test), never end to end by the author. Needs microphone, input-monitoring (optional) and screen-recording permission and an ElevenLabs key |
| Sounds: listen, done, error, pen, whoosh, card, pop, notch | Partial | Nine effects generated with ElevenLabs sound effects (one take each) and wired to events; not matched by ear to the reference, which ships 20+ and derives pen sound from the pen's real speed |
| Permissions onboarding | Partial | A redesigned welcome window (mascot, permission cards, status pills). Input Monitoring is optional (the menu bar can start listening); the reference has a guided drawn onboarding tour, which ORE does not |

## Not built (present in the reference app)

| Area | Reference evidence (class or resource names) | Status |
|---|---|---|
| Pointing at real UI elements and clicking | `ElementLocationDetector`, `ClickyPointerEvaluationDriver`, `GuidedClickTargetScroll`, `DetachedCursorClickPanel` | **Partial.** ORE maps model-supplied screenshot coordinates to a click-through guide. It does not detect controls locally or move the real pointer. |
| Computer control / take-over | `ClickyTakeOverController`, `ClickyTakeOverOverlay`, `ClickyUserInputBlocker`, `ClickyAppDriver` | **Missing** |
| Agents (run Codex / Claude Code tasks, handoff, finished cues) | `CodexAgentSession`, `HandoffManager`, `ClickyAgentCommentaryRelay`, `AgentHarnessRunner*` | **Missing** (ORE only asks Codex for a drawing) |
| Lessons: record, play, print (polaroid warp) | `ClickyLessonRecorder/Player/Printer/Warp/Store` | **Missing** |
| Saved drawings, drawing windows, video recording | `ClickyDrawingWindowPanel`, `ClickyDrawingVideoRecorder`, `ClickyRecentDrawings`, `ClickyInkNoteStore` | **Missing** |
| Edge shelf and pinned cards | `ClickyEdgeShelf*`, pinned cards, drag handles, action buttons | **Missing** |
| Jobs, routines, cron, morning brief | `ClickyJobStore`, `GoodMorningBrief`, `ClickyRoutine*` | **Missing** |
| Integrations (Gmail, Calendar, Spotify, Notes, Reminders, GitHub, Linear, Notion, ...) | `ClickyIntegrationSkills/`, many `.md` skills | **Missing** |
| Browser extension and loopback MCP server | `ClickyBrowserBridge`, `ClickyLoopbackMCPServer`, `ClickyBrowserHost` | **Missing** |
| Dictation correction learning, Apple/Gemini STT | `DictationCorrectionLearner`, `AppleSpeechTranscriptionProvider`, `DictationGeminiTranscriber` | **Missing** (ORE uses ElevenLabs STT only) |
| Gemini / OpenAI realtime voice sessions | `wss://...realtime`, Gemini Live | **Missing** (ORE uses Codex plus ElevenLabs) |
| 18 UI languages | `CFBundleLocalizations` | **Missing** |
| Skills, power-ups, learned how-tos | `CreateSkillPanel*`, `ClickyPowerUpManager`, `ClickyLearnedHowTos` | **Missing** |
| Mission Control / window-picker awareness | `ClickyMissionControlMonitor`, `ClickySystemWindowPickerMonitor` | **Missing** |
| Billing, paywall, accounts, usage cards | `Billing*`, `AgentPaywall*`, `AccountDeletion*` | Out of scope |
| Auto-update, telemetry, crash reporting | Sparkle, PostHog, Sentry | Out of scope |

## Known visual issues in what exists
- A faint streak along the lower-left edge of the 3D ground shadow on dark backgrounds.
- Cursor and chime art are original approximations, not matched to the reference.
- Wash and grain noise are visually similar, not identical, to the reference filters.

## How to read this
The spec in [`clicky-rendering-spec.md`](clicky-rendering-spec.md) covers rendering and timing only. Everything in the
"Not built" table would need its own investigation and spec before it could be reproduced; none of it is covered by the
work so far.

## Reference features reported by a review of the reference's drawing code that ORE does not have
These come from a reviewer's reading of the reference's JavaScript; I have not independently re-checked each one. ORE's mark kinds are:
text, line, underline, curve, circle, ellipse, rect, highlight, arrow, point, card, fill, dot, stage3d and the stage motion and label marks.
- Erase and undo (marks leave with the pen running backwards, everything else fades out).
- Marquee frames (a selection drawn open) and the tinted outlines around real controls.
- Tape, sticky, clipping and polaroid card styles; window-style cards with a title bar and close control.
- Photo marks, molecule scenes, sound accents (tada, ding, nope, stamp, sparkle, whoosh, boing, page turn).
- Drawings continued across turns, and "next question" pills.
- Stage and photo fade-ins (0.35 s and 0.5 s, ease-out), the card spring settle, cursor landing and the click ripple (native code, no numbers available).

## ORE-only repairs applied to the model's output (not behaviour copied from the reference)
These heuristics change what the model drew before it is rendered. They are ORE's own and can be wrong:
- Arrow snapping: a tip that falls 24 to 60 pt short of a target ahead of the arrow is moved onto it. Arrows aimed at parts inside a 3D
  stage, or at blank space further away, are not repaired.
- `point` marks expand into an invisible stop on the target plus four red ticks.
- Near-black or missing 3D part colours are replaced with steel grey.
- Card fitting: while streaming, a card shrinks to content in its own beat (the prompt asks the model to put a card and its content in one
  beat); in one-shot mode (`parse`, `snapshot --validate`) it is fitted to content across all beats, which the live path cannot do.

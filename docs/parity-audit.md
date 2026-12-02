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
| Contrast halo and backdrop-adaptive ink | Done | Uses a screenshot luminance grid; the reference also uses native luminance callbacks |
| Paper cards, grid/dot/plain boards, tinted headers | Done | Ported from the Codex branch |
| Wash fill, pencil grain, highlight swipe | Done | Inks follow the spec's filter contract; exact noise is not byte-identical |
| Handwriting font | Done | Patrick Hand and Barlow (OFL) |
| Voice synchronised to strokes | Partial | Phrase-level fitting plus word-exact ElevenLabs timestamps. Streams audio (starts on the first chunk), falls back audibly to the system voice with an on-screen notice, never stalls (watchdog) and flushes undrawn marks. Verified with a live `diagnose-voice` run on one machine; not yet measured for audible sync error, and the reference's realtime-websocket path is not replicated |
| Pointing without drawing | Partial | A `point` mark sends the cursor to a spot and draws short red ticks beside it, as seen in the reference's demo video; the reference's native click-target pill and landing animation are not replicated |
| Guiding cursor flying to marks | Partial | Flight gate and arc match the spec; the cursor art is original |
| 3D studio: shadows, SSAO, outlines, AgX | Done | Codex-written, hand-merged; one known ground-shadow artefact (see below) |
| 3D labels, motion marks, camera moves | **Missing** | Branch exists (PR #36) written against the old renderer; not ported |
| Live captions | Done | Original; the reference app shows subtitles |
| Notch-style status pill | Partial | Pill with listening/thinking/speaking; the reference app has notch tabs, a drive state and home space |
| Hold-to-talk, mic, screenshot, STT, TTS | Done (untested live) | Needs microphone, input-monitoring and screen-recording permission and an ElevenLabs key |
| Sounds: listen, done, error, pen | Partial | Synthesised and original; not matched by ear |
| Permissions onboarding | Partial | Checklist only; the reference app has a guided drawn onboarding tour |

## Not built (present in the reference app)

| Area | Reference evidence (class or resource names) | Status |
|---|---|---|
| Pointing at real UI elements and clicking | `ElementLocationDetector`, `ClickyPointerEvaluationDriver`, `GuidedClickTargetScroll`, `DetachedCursorClickPanel` | **Missing.** ORE's cursor only visits things it draws; it cannot find a button in a screenshot and move the real pointer |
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

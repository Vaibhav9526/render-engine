# ORE v2 architecture

A clean restart. The v1 code stays on `feat/app-shell` (PR #40) as reference; nothing is deleted. Port a piece only after
reading it, and only with a test or a render that shows it works.

## Modules (dependencies point down only)
| Module | Owns | Must not |
|---|---|---|
| OREScene | marks, beats, timeline, media clock, scene validation | import AppKit or Metal |
| ORERender | Metal ink + paper + 3D stage, overlay window | know about voice or the model |
| OREVoice | ElevenLabs streaming TTS and STT, word events | draw anything |
| ORECursor | follow, flight, landing, name bubble, multi-monitor mapping | own a timeline |
| OREAgent | Codex app-server session, beat stream parser, repairs | touch the screen |
| OREApp | menu bar, notch, settings, permissions, push to talk | contain rendering or timing logic |

## Principles
1. One clock: audio playback position drives everything (marks, cursor, captions). No timers for sync.
2. Continuous voice: the next phrase is requested before the current one ends and scheduled back to back (no per-beat gap).
3. Every module has a self-test that runs headless; renders are checked by looking at them.
4. Look and feel follow Clicky (fonts, cursor, logo, colours from public heyclicky.com assets, recorded in PROVENANCE.md).
5. Honest status: README lists what works, what is unverified, what is missing.

## Work split
- Assets and style tokens: branch `feat/clicky-reference-assets`
- Cursor: branch `feat/guiding-cursor` (ORECursor)
- Voice, scene and timeline: OREScene + OREVoice
- Render (ink, paper, 3D): ORERender, from the REA specs by the judge session

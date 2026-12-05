# Gemini Live voice

Enable **Use Gemini Live voice (experimental)** in Settings or start the menu-bar app with:

```sh
ORE_VOICE=gemini-live .build/release/ore assistant
```

Supply a Gemini API key through `GEMINI_API_KEY` or save it in Settings. The shared Gemini credential helper resolves the environment first, then the macOS Keychain item for service `dev.ore.render-engine`, account `gemini`. The default voice path is ElevenLabs. Set `ORE_VOICE=elevenlabs` to override the stored setting. Gemini Live covers push-to-talk, the menu-bar listening action and spoken follow-up pills. Dictation and the standalone `ore ask` command use their existing paths.

## WebSocket protocol

- ORE selects `gemini-4-live` in its default fast audio mode. The setup sends `models/gemini-4-live`, `AUDIO`, the canvas-specific ORE system prompt and assembly catalog, transcription in both directions, manual activity detection, session resumption and sliding-window context compression. The model's default voice supplies the playback. [Gemini 4 Live model](https://aistudio.google.com/docs/models/gemini-4-live) · [WebSocket API reference](https://aistudio.google.com/api-reference/live)
- The endpoint is `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent`. ORE authenticates using `x-goog-api-key` on the upgrade, following Google's Python SDK. ORE keeps the key out of URLs, WebSocket messages and diagnostics. [WebSocket guide](https://aistudio.google.com/docs/live-api/get-started-websocket) · [Google SDK WebSocket connection](https://github.com/googleapis/python-genai/blob/main/google/genai/live.py) · [Google SDK API key header](https://github.com/googleapis/python-genai/blob/main/google/genai/_api_client.py)
- After `setupComplete`, ORE sends `activityStart`, base64-encoded signed 16-bit, little-endian mono PCM at 16 kHz in `realtimeInput.audio`, and `activityEnd` on release. It decodes 24 kHz PCM from received `modelTurn.parts[].inlineData` and schedules it immediately with `GaplessPlayer`. Input captions come from `inputTranscription`; output captions come from `outputTranscription` and advance with playback. Completed transcripts go into ORE's conversation memory. [Live API overview](https://ai.google.dev/gemini-api/docs/live) · [Google AI Studio docs](https://aistudio.google.com/docs) · [Live API capabilities](https://aistudio.google.com/docs/live-api/capabilities)
- Escape and a new press stop and flush playback immediately, discard queued marks and close the active socket. A server `interrupted` event follows the same local path. ORE keeps the last resumable handle in memory for the next turn, including after `goAway` or a dropped socket. An unexpected mid-turn disconnect asks the user to retry the utterance, since a checkpoint may predate that audio. If setup rejects a stale checkpoint, ORE retries once with a fresh session and includes recent local conversation history in its prompt. **Forget our chat** clears the saved history and closes the Live connection. [Session management](https://aistudio.google.com/docs/live-api/session-management) · [Interruptions](https://aistudio.google.com/docs/live-api/capabilities#interruptions)

## Drawing and audio timing

The Live model uses the non-blocking `draw(beats_jsonl)` tool and is prompted to call it just before narrating the corresponding sentence. The existing say-first parser and scene validator read the tool argument. ORE acknowledges calls by ID with `SILENT` scheduling. This lets narration continue while ORE validates and queues marks, and the same model supplies the narration and drawing cue. [Live tool use](https://aistudio.google.com/docs/live-api/tools#async-function-calling)

Every received PCM chunk gets a start offset calculated from the cumulative sample count. A drawing call is anchored at the end of the audio received so far. The drawing becomes eligible when the output device reaches that offset. The existing cursor and mark planner then run the draw-on. Captions use the server's transcription offset when present and the most recent chunk's start offset otherwise. Tool messages and transcripts can arrive out of order relative to the corresponding words, so these are audio-clock cues with approximate sentence alignment. Late drawing calls can appear near the end of speech.

## Verification and limits

The release selftest uses a local WebSocket server and a muted `GaplessPlayer`. It covers the upgrade request, setup and activity ordering, PCM framing and playback order, transcriptions, tool acknowledgement, interruption, resumption, error mapping and clean close.

Nothing was run against Google. Model availability for a given key, real narration, live tool timing and microphone-to-speaker behavior on a real desktop are unverified. The experimental voice path sends audio and text. Screen capture, screen pointing and hold-and-hover context are available through the default voice path.

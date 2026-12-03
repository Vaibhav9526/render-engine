# Clicky OSS in SwiftPM

`clicky-oss` is a standalone macOS executable built from Farza’s MIT-licensed Clicky at commit `e71105ce091d71dff4d89cf5d8d37ea1df460961`. It uses the macOS SDK from Command Line Tools. [Upstream source](https://github.com/farzaa/clicky/tree/e71105ce091d71dff4d89cf5d8d37ea1df460961), [MIT license](../Sources/ClickyOSS/LICENSE).

## Build and run

```sh
swift build -c release
swift run -c release clicky-oss
```

Click the menu-bar icon to open the control panel. On first launch, the panel shows the permissions needed to use push-to-talk. The app can open without credentials. A voice request needs a configured backend and the applicable macOS permissions. Onboarding uses the upstream hosted video and omits the bundled `ff.mp3` soundtrack.

### Cloudflare Worker

By default, the app uses the Clicky Worker routes. Set `CLICKY_WORKER_URL` to the base URL of your deployment or local Worker.

```sh
CLICKY_WORKER_URL=http://localhost:8787 swift run -c release clicky-oss
```

The app sends POST requests to `/chat`, `/tts`, and `/transcribe-token` on that base URL. The Worker setup lives upstream. [Clicky Worker setup](https://github.com/farzaa/clicky/tree/e71105ce091d71dff4d89cf5d8d37ea1df460961#manual-setup).

### Direct development mode

```sh
CLICKY_DIRECT=1 swift run -c release clicky-oss
```

For each provider request, Clicky looks for a nonempty environment value first. It then checks for a generic-password entry in the macOS Keychain with service `dev.ore.clicky-oss` and the same name as the account.

| Credential name | Direct request |
| --- | --- |
| `ANTHROPIC_API_KEY` | POST Anthropic Messages with the upstream vision payload and SSE streaming. |
| `ELEVENLABS_API_KEY` | POST ElevenLabs text-to-speech with the upstream voice settings. |
| `ASSEMBLYAI_API_KEY` | GET an AssemblyAI token with a 480-second lifetime and open the streaming websocket with that token. |

Use `ELEVENLABS_VOICE_ID` to select a voice available to your account. The default voice ID comes from the upstream Worker configuration. Direct mode uses the same payloads as the Worker.

## Upstream Swift files

| File | Role |
| --- | --- |
| `AppBundleConfiguration.swift` | Reads app configuration from bundle metadata. |
| `AppleSpeechTranscriptionProvider.swift` | Provides an Apple Speech transcription session. |
| `AssemblyAIStreamingTranscriptionProvider.swift` | Fetches a temporary token and streams mic audio over an AssemblyAI websocket. |
| `BuddyAudioConversionSupport.swift` | Converts audio buffers to mono PCM16 and builds WAV payloads. |
| `BuddyDictationManager.swift` | Coordinates mic capture, transcription, finalization, and audio levels. |
| `BuddyTranscriptionProvider.swift` | Defines the transcription interfaces and selects the configured backend. |
| `ClaudeAPI.swift` | Sends screenshot and text messages to Claude and decodes SSE text deltas. |
| `ClickyAnalytics.swift` | Defines upstream tracking events and routes them to the local no-op shim. |
| `CompanionManager.swift` | Coordinates permissions, push-to-talk, conversation history, Claude, speech, and pointing. |
| `CompanionPanelView.swift` | Renders the SwiftUI menu-bar panel with permissions, model selection, and controls. |
| `CompanionResponseOverlay.swift` | Defines a response bubble and waveform view. |
| `CompanionScreenCaptureUtility.swift` | Captures and labels JPEGs from connected displays with ScreenCaptureKit. |
| `DesignSystem.swift` | Defines shared SwiftUI colors, dimensions, and control styling. |
| `ElementLocationDetector.swift` | Implements a separate Claude vision helper for locating elements and mapping coordinates. |
| `ElevenLabsTTSClient.swift` | Requests synthesized audio and plays the response with `AVAudioPlayer`. |
| `GlobalPushToTalkShortcutMonitor.swift` | Detects modifier presses and releases through a listen-only `CGEvent` tap. |
| `MenuBarPanelManager.swift` | Draws the status-item icon and positions and dismisses the floating `NSPanel`. |
| `OpenAIAPI.swift` | Implements the optional OpenAI vision client. |
| `OpenAIAudioTranscriptionProvider.swift` | Buffers speech and sends WAV audio to OpenAI for transcription. |
| `OverlayWindow.swift` | Hosts the blue cursor, waveform, and response UI and animates flights on each display. |
| `WindowPositionManager.swift` | Handles Accessibility and Screen Recording permission flows and window placement. |
| `leanring_buddyApp.swift` | Declares the SwiftUI entry point and starts the menu-bar app. |

## Local changes

- Added the `clicky-oss` target, embedded its permission metadata, and selected accessory activation without registering a login item.
- Replaced PostHog and Sparkle with no-ops and removed the onboarding email form and its FormSpark submission.
- Added Worker URL configuration and direct requests for Claude, ElevenLabs, and AssemblyAI, with lazy credential lookup and error messages that omit provider bodies and tokens.
- Kept the code-drawn icon and existing SF Symbols. The SwiftPM build omits the asset catalog and bundled media.

See the [upstream notice](../Sources/ClickyOSS/NOTICE.md) for the full file-by-file change list.

## Differences from ORE

| Feature | Clicky OSS | ORE |
| --- | --- | --- |
| Element pointing | The live assistant parses Claude’s `[POINT:x,y:label:screenN]` tags. The vendored `ElementLocationDetector` is a separate vision helper and has no caller in this revision. | `AgentPrompt` asks the Codex agent for a structured `point` mark on the canvas grid. The renderer draws red ticks beside the target. |
| Cursor overlay | `OverlayWindow` follows the pointer with a blue cursor, then takes a Bézier flight to the target display and back. | `Timeline` and the renderer drive a guiding cursor along annotation legs, timed to marks and speech. |
| Menu-bar controls | A borderless SwiftUI `NSPanel` uses `DesignSystem` tokens and contains the permission and model controls. | `Assistant` uses an AppKit `NSMenu`, a separate settings window, and a notch surface. |
| Speech recognition | AssemblyAI receives mic audio while the push-to-talk session is active and returns turn transcripts over a websocket. | `Assistant` sends a recorded WAV to ElevenLabs after push-to-talk ends. |
| Display capture | ScreenCaptureKit labels each display’s JPEG and maps pointing tags back to the correct display. | `ScreenCapture` uses `screencapture` and `sips` to scale one main-display PNG to the canvas width. |

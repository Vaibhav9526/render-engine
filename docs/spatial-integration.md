# Spatial context: how the app shell uses it

`ORESpatial` is self-contained (it depends only on `OREScene`). The shell makes three calls. Nothing here is wired yet:
`AppShell.swift` is owned by PR #48 and is not edited by this feature.

## The three calls

```swift
// 1. Once, in the shell: one session, main actor.
private let spatial = SpatialSession()          // follows the display under the pointer

// 2. Keys down (in beginListening, when the hold-to-talk shortcut starts):
spatial.begin()                                  // paints the trail, starts recording the pointer

// 3. Keys up (in endListening), before the agent turn is built:
let spatialQuestion = await spatial.end()        // SpatialQuestion?; nil for a tap or a tiny wiggle
let turn = SpatialTurnInput(spoken: question, spatial: spatialQuestion)
try await agent.answer(turn.text, canvas: canvas,
                       screenshots: screenshotFile.map { [$0.image] } ?? [],     // the full-screen image, unchanged
                       extraImages: turn.attachments, ...)                       // see "Agent side" below
withExtendedLifetime(turn) {}                    // owns the temporary crop file until the turn ends
```

- On a cancelled turn (`cancelTurn()`), call `spatial.cancel()`.
- `end()` runs the Accessibility probe off the main thread and the crop capture with ScreenCaptureKit, so run it in
  the same `Task` that transcribes, in parallel with transcription, not on the key-up path.
- `begin()` is cheap and must be on the main thread; the trail overlay window is click-through and above full-screen apps.

## What the shell gets

`SpatialQuestion`: `gesture` (hover, circle, stroke), `focus` (display points, top-left origin), `element` (role, title,
description, value, app), `context` (parent chain, nearby labels within about 200 px, selected text), `isDesktop`,
`cropPNG` and `cropPixels` (the screenshot cropped to `focus`, our overlay excluded), `cropUnavailable` (the reason when
there is no image) and `prompt` (one paragraph for the model).

`SpatialTurnInput(spoken:spatial:)` appends `[Screen context] <prompt>` to the transcribed question and writes the crop to a
0700 temporary folder that is deleted when the value is released.

## Permissions (nothing here prompts)

| Permission | Without it |
|---|---|
| Input Monitoring (key watch, the shell's job) | the shell never calls `begin()` |
| Accessibility | no `element`/`context`; the gesture, the crop and `isDesktop` (from the window list) still work |
| Screen Recording | `cropPNG` is nil and `cropUnavailable` says why; the prompt still describes the spot and the element |

The trail itself needs none of them. The crop is of the focus region only; the whole display is never captured.

## Agent side

`CodexAgent.answer` currently takes `screenshots: [AgentScreenshot]`, each tied to a `ScreenshotDisplay` used for
point-tag coordinates. The crop is not a display, so it should be passed as a plain extra image (`attachments` of
`CodexAppServer.ask` accepts any local image URL) and the user prompt should list it after the screens: "Image N is a
crop of the region the person pointed at; use the screen image for pointing coordinates." That change is in OREAgent
and the shell, so it waits for PR #48 to merge.

## Privacy rules built in

- Secure text fields (`AXSecureTextField`) and fields that name themselves password, passcode, secret, token, API key,
  card number, CVV, PIN, OTP or SSN never have their value, selection or neighbouring text read.
- Everything is bounded: values 160 characters, selection 200, at most 6 nearby labels and 300 characters of them.
- The crop is capped at 1600 px on its longest side and is never written outside the temporary folder.

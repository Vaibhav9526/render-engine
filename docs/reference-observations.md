# What the reference app's bundled videos show

Observed by extracting frames from three videos bundled with the reference app (read-only; the app was never run). This is
behaviour only; no frames or assets are reproduced in this repository.

| Video | Length | What it shows |
|---|---|---|
| `clicky-spatial-demo.mp4` | 5 s | Hands on a laptop keyboard, with a finger on a key at the bottom-left (fn / control area): the push-to-talk gesture. A screen recording of an anatomy chart: a **thin salmon marker stroke** is drawn beside the standard small black macOS arrow, with a few **short red tick marks** next to it (an emphasis mark used when pointing). |
| `clicky-drive-sample.mp4` | 10 s | A person talking to the camera holding a clip-on microphone. No interface visible. |
| `onboarding-intro-v2.mp4` | 118 s | The same person talking, with a blue progress bar along the bottom edge. No interface animation. |

## What this does and does not tell us
- The guiding cursor in the demo looks like the **ordinary macOS arrow**, not custom artwork; the drawing is a marker highlight.
- Pointing is shown by **small red tick marks beside the cursor**; ORE has no pointing-only mark yet.
- The hold-to-talk key appears to be at the bottom-left of the keyboard (fn / control).
- The videos give **no usable timings or curves** for the mascot, notch tabs, wiggle or sparkle animations. Those still need either the
  decompiled app (the Swift function names are stripped, so locating the view bodies is slow) or a recording of the live app.

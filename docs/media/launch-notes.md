# Launch film notes

The film is 27 seconds at 30 fps. Fresh, authored demonstration beats run offscreen through ORE’s BeatStreamParser, StageBuilder, and Metal InkRenderer. The guide uses ORE’s PenPath, PenFollower, and GuideInkTip. The workspace and data are illustrative. Model selection and live latency were outside this run.

| Time | Answer mode | What to look for |
| --- | --- | --- |
| 00:00–00:03 | Opening result | The fan turns with part-attached labels. |
| 00:03–00:05.95 | Screen guidance | The guide lands at Export. ORE draws the capsule around the button in the sample interface and holds it while the direction is spoken. |
| 00:05.95–00:09 | Screen explanation | An arrow ends where the queue starts dropping at noon. The handwritten note completes before the spoken takeaway. |
| 00:09–00:14 | 2D sketch | The guide follows the measure, compare, and adjust loop. The return arrow finishes just before the cut. |
| 00:14–00:21.75 | Moving 3D | The base and motor arrive first, then the blades begin to turn. The shroud and its supports appear and stay fixed. Leaders grow from the features. The shot uses ORE’s yaw control and part-loop animation. |
| 00:21.75–00:23.10 | Info card | ORE’s info card gives two short fan-speed options. |
| 00:23.10–00:24.85 | Words only | ORE’s native offscreen preview shows the speaking state and a caption for the spoken sentence. |
| 00:24.85–00:27 | End | ORE and the CTA, Explore the repo. |

The film covers the five router answer modes and gives screen guidance and screen explanation separate examples. Optional answer additions include contextual Wikipedia photos and follow-up suggestions. Standalone transcription is a separate utility. The [README](../../README.md#what-it-does) includes longer crusher and flowchart examples.

## Asset provenance

- The demo fixtures, sample workspace, editorial design, and music bed were made for this film. Typography uses macOS system type and ORE’s [Patrick Hand font](../../Sources/ORERender/Resources/Fonts) under the SIL Open Font License.
- Contact, pen, build, transition, card, and end cues reuse the repository owner’s existing [ElevenLabs generations](../../Sources/OREApp/Resources/Sounds/README.md). The film trims and levels those clips. The edit required zero new ElevenLabs calls.
- Narration was generated locally with Piper’s en_US-ljspeech-medium voice, trained on public-domain LJ Speech recordings. The trimmed AAC stem is included for reproducibility. [Voice model card](https://huggingface.co/rhasspy/piper-voices/blob/bae641d/en/en_US/ljspeech/medium/MODEL_CARD)
- The speaking meter and caption are from ORE’s offscreen preview. The [editing references](launch-references.md) were used for study.

Build ORE with `swift build -c release`, then run `Samples/video/render.sh` from the worktree. The script uses the bundled effects and cached narration with AVFoundation. Run `swift Samples/video/Verify.swift docs/media .build/video` to check the encode and extract review sheets.

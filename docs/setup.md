# Running ORE on a new machine

ORE needs macOS (Metal, AppKit). Each machine uses its own credentials; nothing secret is stored in the repository.

## Build
```
swift build -c release
.build/release/ore selftest          # offline checks, no network
```

## Credentials
Environment variables win over the key file. The key file is `~/.config/ore/keys.json` (mode 0600, or `ORE_KEYS_FILE`), with
accounts `ELEVENLABS_API_KEY`, `ELEVENLABS_VOICE_ID`, `sarvam` and `gemini`. The Settings window writes the same file.

| Variable | Needed for |
|---|---|
| `SARVAM_API_KEY` | the default model provider (DeepSeek V4.1 Flash on Sarvam) |
| `ELEVENLABS_API_KEY`, `ELEVENLABS_VOICE_ID`, `ELEVENLABS_MODEL_ID` | speech and transcription |
| `GEMINI_API_KEY` | only when `ORE_PROVIDER=gemini` |

## Run the assistant
Launch from the repository folder (the provider profile is read from `Samples/eval`, or set `ORE_EVAL_DIR`):
```
ORE_VOICE=elevenlabs .build/release/ore assistant
```
`ORE_VOICE=elevenlabs` keeps the normal voice path even when the Gemini Live switch is on in Settings.

## Behaviour switches
| Variable | Default | Effect |
|---|---|---|
| `ORE_PROVIDER` | `sarvam` | `sarvam`, `codex`, `opencode`, `gemini` |
| `ORE_SARVAM_REASONING` | `low` | thinking for drawing and research steps: `none`, `low`, `medium`, `high`, `max`. `low` matched `medium` on the live Colosseum and desk lamp at about half the time. |
| `ORE_SARVAM_SEND_IMAGES` | Settings | `1` sends the screenshot to Sarvam (needed to answer about the screen) |
| `ORE_NO_REFERENCES` | unset | set to stop the Wikipedia lookup (subject words only are sent; never the screen) |
| `ORE_AGENT_DUMP` | unset | appends the model's raw scene commands to this file |

## Live evaluation
`Samples/regress/run.sh <outdir> <first> <last>` asks each question in `Samples/regress/queries.txt` (or `ORE_QUERIES=<file>`,
e.g. `Samples/regress/heldout.txt`) through the live provider and renders frames at `ORE_TIMES` seconds.
`python3 Samples/regress/summarize.py <outdir> <queries>` writes `results.tsv`: parts, labels, beats, geometry features the model
chose (blob, extrude, lathe, clip, thick, around), research result, paid calls and time to the first drawn beat.
Held-out subjects in `heldout.txt` are kept out of every prompt example.

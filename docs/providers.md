# Model providers

ORE talks to its model through the `AgentProvider` protocol (`Sources/OREAgent/AgentProvider.swift`). A provider receives the
instructions and the question and delivers the model's raw text (say-first JSON Lines) through `onText`; `CodexAgent` feeds
that text to `BeatStreamParser`. Choose one with `ORE_PROVIDER`:

| value | route | streaming |
|---|---|---|
| `codex` (default) | Codex CLI app-server (`CodexAppServer`), unchanged | yes, text deltas as written |
| `opencode` | `opencode run --format json -m opencode/<model> "<message>"` | **no**, one text event at the end |

## opencode

- Model: `ORE_OPENCODE_MODEL` (default `deepseek-v4.1-flash-free`; a bare name is placed under `opencode/`).
- Executable: `ORE_OPENCODE_EXECUTABLE` (default `opencode` on PATH).
- The child process runs in `/tmp` with only `PATH` and `HOME` in its environment, with a 150 s timeout.
- The instructions and the question are sent as one message (the CLI has no separate system prompt flag).

### It does not stream (measured)

The CLI prints `step_start`, then ONE `text` event holding the whole answer, then `step_finish`. Measured with the free
deepseek model: about 9 s for a short answer and about 58 s for a 3D answer (a later bake-off smoke run: 50 s for the jet
engine). `OpenCodeProvider` therefore calls `onText` once, after the whole answer exists. Say-first narration starts only
then, so the person waits in silence for the whole generation, unlike Codex, where the first sentence is spoken while the
marks are still being written. This is a property of the route, not something the provider can hide.

### Screenshots

This route has no image input. Attachments are ignored and a note is written to stderr. The free tier should not be sent
screenshots anyway (they may be retained or used for training), so screen-aware questions should stay on Codex.

## Bake-off

```
ore bakeoff --models codex,opencode/deepseek-v4.1-flash-free,opencode/hy4-flash-free \
            --prompts builtin --runs 1 --out /tmp/bakeoff [--limit N]
```

`--prompts` is `builtin` (seven 3D or card prompts and two talk-only questions) or a text file with one prompt per line
(`#` comments). Per run it records the raw text (`.txt`), a PNG at t = 12 s on a light backdrop, and these metrics: wall time,
time to the first text (equal to wall time on non-streaming routes), beats, valid JSON lines, stage3d parts, labels, mark kinds,
whether `StageBuilder.inkScene` yields a stage, whether the render is non-blank, and for talk prompts whether there are no marks.
`report.md` has a per-run table and a per-model summary; `contact-sheet.png` tiles prompts (rows) by models (columns).
A model that fails (for example Codex over its usage limit) is recorded as an error row, and the run goes on.

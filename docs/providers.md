# Model providers

ORE talks to its model through the `AgentProvider` protocol (`Sources/OREAgent/AgentProvider.swift`). A provider receives the
instructions and the question and delivers the model's raw text (say-first JSON Lines) through `onText`; `CodexAgent` feeds
that text to `BeatStreamParser`. Choose one with `ORE_PROVIDER`:

| value | route | streaming |
|---|---|---|
| `codex` (default) | Codex CLI app-server (`CodexAppServer`), unchanged | yes, text deltas as written |
| `opencode` | `opencode run --format json -m opencode/<model> "<message>"` | **no**, one text event at the end |
| `gemini` | Gemini REST `generateContent` with `alt=sse` (`GeminiProvider`) | yes, SSE text deltas |

## gemini

Docs read on 2026-12-05 (the old ai.google.dev URLs redirect to these):
https://aistudio.google.com/docs/models, https://aistudio.google.com/docs/thinking,
https://aistudio.google.com/docs/google-search, https://aistudio.google.com/docs/terms,
https://aistudio.google.com/docs/api/generate-content, https://aistudio.google.com/docs/interactions-api.

- **Models chosen.** Default `gemini-4-hydrogen` (the fast, efficient Gemini 4 tier; the docs list image input). Stronger tier
  `gemini-4-carbon` ("strongest reasoning model"). Select with `ORE_GEMINI_MODEL=<id>` or `flash` / `pro`; the bake-off takes
  `gemini/<model>` (`gemini/pro`, `gemini/flash`, bare `gemini`). The docs name no "Flash"/"Pro" in Gemini 4; the older
  `gemini-3.8-flash` also works by id. Model ids are validated (letters, digits, `.-_`) so they cannot change the URL path.
- **API.** `POST {base}/models/{model}:streamGenerateContent?alt=sse`. Google calls `generateContent` "legacy" but "fully
  supported" and recommends the newer Interactions API for new projects; I used generateContent because its request shape
  (`systemInstruction`, `inlineData`, `generationConfig.thinkingConfig`, `tools:[{"google_search":{}}]`) is documented and
  stable. Moving to Interactions later only changes `GeminiRequest` and `GeminiSSEParser`.
- **Key.** `GEMINI_API_KEY` first, then Keychain (service `dev.ore.render-engine`, account `gemini`, saved in Settings).
  Sent only in the `x-goog-api-key` header; never in the URL, never logged; server error text is redacted.
- **Thinking.** `AgentEffort` maps to `thinkingConfig.thinkingLevel` LOW / MEDIUM / HIGH (Gemini 3 and later) or
  `thinkingBudget` 512 / 2048 / 8192 (2.5). Thoughts are not requested. The uppercase level names follow the REST enum list.
- **Errors.** 400 bad key, 400 other, 403, 404 (model), 429 (with `retryDelay` or `Retry-After`), 5xx, prompt block or
  SAFETY finish, empty answer, timeout (90 s), each as one plain sentence. Escape cancels the HTTP stream.
- **Screenshots and privacy.** Inline JPEG parts (long edge at most 1568; if resized, the prompt tells the model to give
  coordinates in original pixels). Sent ONLY when Settings > "Send screenshots to Gemini" is on (default OFF;
  `ORE_GEMINI_SEND_IMAGES=1|0` overrides). The app cannot tell whether a key is on the free tier. Per the terms, free-tier
  ("unpaid") prompts and responses are used to improve Google products and may be read by human reviewers; paid-tier are not.
  With the toggle off the model is told no image is attached and must not point at the screen.
- **Reference research** (`ReferenceResearch`). For a 3D or drawing ask whose object is not an authored assembly, the answer
  is TWO calls: step 1 speaks 3 to 4 talk beats while a grounded research call (`google_search`, strict JSON, 6 s budget,
  validated, at most 24 parts, text capped, `{}[]"` stripped, block at most 3000 bytes) runs in parallel; step 2 writes the
  card, stage3d, labels and suggestions with the `REFERENCE (verified by search)` block, and its beats continue the same
  parser, so the scene builds in after the first sentences. Research failure or timeout still runs step 2 without a block.
  Up to 3 images from `ore ask "..." --image file.png` go to the research call (they are explicit, so the toggle does not
  gate them). `ORE_GEMINI_RESEARCH=0` disables it. Research output is not forced to `responseMimeType` JSON because the docs
  do not say it combines with grounding; the reply is parsed and validated instead.
- **Untested without a real key:** every live call (auth, real SSE framing, real error bodies, thinking level names, grounded
  search output, image acceptance, the Test button), and the two-step quality and latency. Everything else runs against a
  loopback URLProtocol stub in `ore selftest`.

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

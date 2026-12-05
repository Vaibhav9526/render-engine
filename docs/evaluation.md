# Evaluation and tuning layer (`ore eval`)

The request was to "train" Codex, OpenCode and Gemini until they replicate any object at 99 percent with perfectly aligned
voices. Models cannot be fine-tuned from this repo. What can be done, and is done here, is a measurable loop:

1. a **held-out suite** of objects the project has never shown a model,
2. **objective metrics** with stated formulas, so a number means something,
3. a **visual judge** step for what metrics cannot see (realism),
4. a **tuning loop** that changes only what we send (per-provider profile, gold exemplars, learned rules) and repairs references afterwards.

No number here is a claim about any provider until `ore eval` has been run against that provider. The scripted `fake` provider
exists to prove the metrics themselves.

## The suite (`Samples/eval/suite.json`)

Ten objects, none of them in the authored assembly library, the tests or the samples (a selftest checks the library, and the
repo was grepped): **printing-press, theodolite, trebuchet, crossbow, hot-air-balloon, tide-mill, cuckoo-clock, hand-pump,
spinning-wheel, sextant.** Each entry holds the user question and a reference checklist written by hand:

- `parts`: required parts, each with accepted synonyms (matched on letters and digits, so `balance_wheel` = "balance wheel");
- `relations`: `a above | below | inside | touches | leftOf | rightOf b` on the real mesh bounds;
- `proportions`: ratio of one dimension of part `a` to part `b` (`*` = whole model; dims `width height depth length max min`, or a
  self ratio such as `height/width`), each with a tolerance;
- `forbidden`: parts that must not appear;
- `facts`: 4 to 5 sentences the narration must cover, as groups of alternatives (every group must be hit);
- `optionalParts`: extra vocabulary used only to spot hallucinations; `minLabels`.

Gold exemplars (`Samples/eval/exemplars/*.jsonl`) are different objects (winch, scissor jack, ballista, telescope, water clock,
two-stroke engine, Greek temple); a selftest fails if an exemplar names a suite object, and the runner also excludes suite ids.

## Metrics

All are 0 to 1 and pure functions of the raw text and a duration model (`Sources/ore/EvalMetrics.swift`). Geometry metrics use the
real built `StageScene` meshes (`StageRenderer.measureParts`), so they need Metal.

| metric | weight | definition |
|---|---|---|
| structure | 8 | mean of: JSON lines / non-empty lines; beats parsed / JSON lines; marks kept by the validator / marks written; beat count in 6 to 12 (1), 3 to 14 (0.5), else 0 |
| coverage | 18 | required parts present (by name or synonym) / required parts |
| proportion | 15 | mean over relations (1 or 0) and ratios (1 inside the tolerance, falling linearly to 0 at three tolerances); a missing part scores 0 |
| labelTruth | 14 | labels that have text, resolve to a drawn part and whose leader ends within 10 pt of that part's projected mesh outline, over max(labels, minLabels) |
| alignment | 13 | per label, one third each: the part is named in the same beat's sentence; the label starts (after `LinePlanner` and `StageEntry.labelStart`) inside that sentence's audio window (+0.3 s); it was requested after its part has grown in. Mean over max(labels, minLabels) |
| voice | 9 | marks whose planned start is not before their sentence and not more than 0.3 s after its end, in a sentence that has words, over all marks |
| hallucination | 9 | 1 minus a third per part the narration names (checklist vocabulary) that the stage does not contain |
| facts | 10 | facts covered by the narration / facts |
| blanks | 4 | 1 if the rendered frame is not empty, times the share of labels that have text |

`score = 100 * sum(weight * metric)`. **Accuracy** is the mean checklist pass rate: passed items over (parts + relations +
proportions + forbidden + facts + 1 for "enough valid labels"). Latency (first beat, first mark, wall) is reported, not scored.
The report prints "99% target MET" only when accuracy is at least 99% over at least one run of every object.

Duration model: sentence seconds = max(1, characters / 14). Marks are scheduled on that clock. With `--voice`, each sentence is
synthesised with the app's ElevenLabs credentials and the real duration replaces the estimate for the **audio** clock while marks
stay scheduled on the estimate. That is the worst case, and it measures how good the estimator is (`voiceEstimateError`).

## Running it

```
swift build -c release
.build/release/ore eval --providers fake,codex,opencode/deepseek-v4.1-flash-free,gemini/<model> \
    --suite builtin --runs 3 --out eval-out [--voice] [--learn] [--no-profile] [--objects id,id]
.build/release/ore eval --report-only --out eval-out      # after filling judge-scores.json
```

Run it from the repo root (or set `ORE_EVAL_DIR`). Provider setup is the app's: Codex needs the `codex` CLI logged in
(`ORE_CODEX_MODEL`, `ORE_CODEX_EFFORT`); OpenCode needs `opencode` (`ORE_OPENCODE_EXECUTABLE`, `ORE_OPENCODE_MODEL`); Gemini uses
its key and `gemini/<model>` as in the bake-off; `ORE_PROVIDER` picks the provider (and so the profile) for the live app. `fake`
replays `Samples/eval/fake/<object>.<variant>.jsonl` (`fake` = good, `fake/bad-labels`, `fake/bad-missing`, `fake/bad-early`,
`fake/bad-ghost`) and has answers for three objects only, so use `--objects trebuchet,crossbow,cuckoo-clock` with it. A provider that fails
is an error row, not a crash. Adding a provider is one `case` in `EvalProviders.make`.

Output per run: `<provider>__<object>__<n>.txt` (raw), `.png` (the full frame), `.sheet.png` (3-angle contact sheet), plus
`metrics.json`, `report.md`, `judge-prompt.md`, `judge-scores.json`.

## Reading the report

Per provider: accuracy, perfect runs, mean score raw and after repair, mean realism, latency. Then object x provider (score /
pass rate), per-metric means (a low column says what to fix), errors, and the eight worst runs with the failing items and the raw
model line. "After repair" shows what the reference repair would have rescued; the raw score is the honest model quality.

## Visual judge

`judge-prompt.md` lists, per object, the checklist and the contact sheets. A separate judge (a person or a Claude) opens each
`.sheet.png` and writes `{"provider/object-id": {"realism": 0-5, "notes": ""}}` into `judge-scores.json`; `--report-only` merges
it. Scale: 0 blank, 3 recognisable but crude, 5 textbook illustration.

## Tuning loop

1. **Profile** `Samples/eval/profiles/<provider>.json`: `effort`, `notes`, `exemplarCount` (0 to 3), `repair` (off, lenient, strict),
   `learned`. One hook, `ProviderProfile.current` (by `ORE_PROVIDER`), is read by `CodexAgent` for every provider and passed to
   `AgentPrompt.instructionsWithCatalog(canvas:profile:question:)`.
2. **Exemplars**: up to 3 gold answers chosen by keyword for the question and added as few-shot. The prompt is capped at 24000
   bytes (the base is about 20.2 KB, so there is room for about two short exemplars); the cap drops exemplars first, then lessons,
   then notes, never the base.
3. **`--learn`**: failure tags become ranked one-line rules (at most 6, each with the number of runs that showed it) written into
   the provider's profile. Re-run and compare with `--no-profile` for the before and after.
4. **Repair pass** (`AgentRepair`, run in `LiveInk` before drawing): fixes references only, such as near-miss part names, labels for
   nothing, duplicate or text-less labels. It never changes a part, size, position or proportion.

## What this does not measure

- **Visual realism.** Only the judge step sees it. A model can name parts correctly and build ugly junk that passes coverage.
- Part coverage trusts names: a part called "balance wheel" counts even if its shape is wrong (proportions and the judge limit that).
- Facts are keyword groups, not understanding. Accuracy of facts is not checked beyond the checklist.
- The checklists are one author's reading of each object. Tolerances are wide on purpose.
- Metrics on the `fake` provider prove the metrics, not any model. Nothing here has been run against a real provider by the author.
- Latency and real audio durations exist only with real providers and `--voice`.
- 99 percent on this suite is 99 percent of these checklists on these ten objects, not "any object".

## First real results (2026-12-05)

Ten held-out objects, one run each, no voice. Mean score and checklist pass rate (items passed over items checked). Scores are
over the objects that finished; timeouts and quota errors are not counted, so compare with care: one run per object is noisy.

| Provider | Setup | Scored | Mean | Checklist |
|---|---|---|---|---|
| gemini-4-hydrogen | profile (2 examples), first 10 runs | 10 | 84.2 | 77% |
| codex | no profile | 9 of 10 | 90.6 | 84.5% |
| codex | 2 example answers + 6 learned rules | 10 | 74.1 | 66.1% |
| codex | 6 learned rules only | 10 | 86.7 (90.7 without the crossbow) | 77.7% |
| opencode / deepseek-v4.1-flash-free | no profile | 8 of 10 | 90.5 | 85.9% |
| opencode / deepseek-v4.1-flash-free | 2 example answers | 7 of 10 | 88.9 | 82.7% |

What this says, and what it does not:

- The two gold example answers made Codex clearly worse (three mechanical objects collapsed to 0 to 6 parts) and did not help
  opencode, so `exemplarCount` is now 0 for every provider. Learned rules did not move the score either (the same mean on the nine
  objects that finished in both runs), so the shipped profiles carry no rules. `--learn` and the exemplar store remain, to be
  re-tested with more runs per object.
- Nothing is near the 99 percent target. Checklist pass rates sit between 77 and 86 percent.
- The crossbow is hard for Codex (50 in both profile runs, a timeout in the baseline).
- Gemini could not be tuned further: the free tier allows 20 requests per model per day and the quota was used up.
- Visual realism is not part of these numbers.

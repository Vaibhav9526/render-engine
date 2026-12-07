# The Clicky standard: what the real product draws, and when

Measured from the owner's screen recordings of the real Clicky (HeyClicky) and one of ORE, plus public sources. The recordings
are not in the repo. Frames were pulled every 2 s (6 s for the long early clips) with AVFoundation and read as contact sheets.
Sizes are read off 480-pixel-wide contact-sheet cells of a 2940-pixel-wide screen, so treat them as plus or minus 2 points of
percentage. Times are seconds from the start of each clip, plus or minus 1 s (2 s sampling). There is no audio in the analysis:
"label written with its sentence" is inferred from timing, not heard.

Tags: **OBSERVED** (seen in frames), **PUBLIC-SOURCE** (a public page, cited), **INFERRED** (our reading, not proven).

## Recordings used

| # | file (Desktop) | screen | what was asked (inferred from the answer) |
|---|---|---|---|
| 1 | `Screen Recording 2026-12-07 at 11.47.10 PM.mov` | dark (Excalidraw) | how a gyratory crusher works (Clicky) |
| 2 | `Screen Recording 2026-12-07 at 11.46.25 PM.mov` | dark | the same question answered by ORE |
| 3 | `Screen Recording 2026-12-08 at 12.14.10 AM.mov` | dark | a gear train (Clicky) |
| 4 | `Screen Recording 2026-12-08 at 12.15.28 AM.mov` | dark | what an amoeba is (Clicky) |
| 5 | `Screen Recording 2026-12-08 at 12.16.45 AM.mov` | dark | wiring an Arduino Uno, TB6612 driver and motors (Clicky) |
| 6 | `Screen Recording 2026-12-08 at 12.18.07 AM.mov` | dark | where the eraser is, then where Ask Gemini is (Clicky) |
| 7 | `Screen Recording 2026-12-08 at 12.19.33 AM.mov` | light (sarvam.ai) | show Gargantua, then a matte black camera (Clicky) |
| 8 | `Screen Recording 2026-12-05 at 4.14.04 PM.mov` | dark | a fountain, a volcano, a third object (owner-supplied; not labelled, judged Clicky by its pills) |
| 9 | `Screen Recording 2026-12-04 at 7.41.42 PM.mov` | light (ElevenLabs) | point at Producer, then a turbofan (Clicky; docs/reference-recording-notes-2.md) |
| 10 | `Screen Recording 2026-12-03 at 3.31.34 PM.mov` | busy blue wallpaper | the lever rule (Clicky; docs/reference-recording-notes.md) |

## Measured facts

### Size and placement (OBSERVED)
- 3D model width as a share of the screen: crusher 22%, gear plate 29 to 35%, amoeba body 20%, Arduino group 34%, planet 29%,
  camera 24%. **Mean about 26%, range 20 to 35%.** With its label columns the crusher spans about 40%.
- Models sit near the centre (crusher, gears, Arduino) or left of centre when a side card shares the screen (amoeba, Arduino
  after its wiring key appears).
- The light card behind a model on a light page: about 50 to 53% of the width and 55 to 58% of the height (planet, camera);
  the turbofan card on the ElevenLabs page about 40% by 55%.
- Info cards and photo cards: about 20 to 23% of the width, to the right of the model.

### Pace (OBSERVED unless marked)
- Notch states: Listening about 4 to 8 s, Thinking about 2 to 4 s, then Speaking. The model appears **with the first spoken
  sentence** (crusher 14 s, gears 20 s, amoeba 16 to 18 s, Arduino 20 s, planet 16 s, camera 40 s).
- Whole answer, first part to last label: 22 s (crusher), 16 s (gears), 14 s (amoeba, then the quiz card 12 s later), 16 s
  (Arduino including the wiring key).
- Turning: models swing back and forth rather than spin a full turn. The gear plate faces front at 24 s and 36 s and is edge-on
  at 30 s and about 43 s, so **about 12 to 13 s per swing cycle** (INFERRED from 2 s sampling).

### Build order (OBSERVED)
- Crusher: the cut-open shell (14 s), then the cone and shaft (16 to 18 s), then labels, then rocks start falling (30 s).
- Gears: the back plate first (20 s), then gears one by one, left to right (1 at 20 s, 3 at 22 s, 4 at 24 s, a second row by
  26 s), the output wheel last (about 32 s).
- Arduino: both boards (20 s), motors (22 s), chips (24 s), wires (26 s), the battery last (34 s).
- Camera: the body, then the lens (40 to 44 s). Fountain: the pool, then the water drop. Volcano: the cone, then lava, then smoke.
- **Rule: biggest structural piece first, then working parts, then small details and connectors, moving or flowing things last.**

### Labels (OBSERVED)
- Count per answer: crusher 4, turbofan 5, gears 3, amoeba 3, Arduino 3, lever 3, planet 0, camera 0, fountain 0, volcano 0.
  **3 or 4 when the answer explains parts (5 once); none when it only shows an object.**
- Labels arrive one or two at a time, 4 to 8 s apart: crusher +6, +6, +14, +22 s after the model; gears +8, +12, +16; amoeba +4,
  +8, +12; Arduino +8, +8, +14. A label appears only once its part is on screen (the battery label waits for the battery).
- Plain handwritten text with a thin straight leader, in columns left and right of the model, never on an empty box.

### Media and backing (OBSERVED)
| medium | seen in | backing |
|---|---|---|
| 3D model, frameless | crusher, gears, amoeba, Arduino, fountain, volcano (all on dark screens) | **none** (6 of 6 on dark) |
| 3D model on a light-grey titled card | planet, camera (light page), turbofan (light page), lever (busy wallpaper) | **light-grey card** (4 of 4 on light or busy), even behind the black planet and camera |
| info card (light, small caption, bold title, 2 to 4 lines with coloured dashes or icons) | Arduino wiring key, amoeba quiz "One cell or many?" | always light, even on a dark screen; comes **last** (16 s and 26 s after the model) |
| photo card (polaroid, real photo, handwritten caption) | amoeba (micrograph), Gargantua (film still) | arrives **with** the model, to its right |
| 2D chart in a light card | lever rule phase diagram (busy wallpaper) | light card |
| pointing | eraser (dashed rounded ring + tag "Click Eraser"), Ask Gemini (hand-drawn arrow), Producer (capsule + underline) | none; no drawing at all |
| next-step pills | crusher, amoeba, Arduino, fountain, turbofan | at the top, after the answer |

- Every drawing clears when the answer ends; pills stay.
- A dark backing was never seen. A white page behind a 3D model on a dark screen was never seen.

### Talk only
- No recording shows a talk-only answer. **PUBLIC-SOURCE:** the open-source Clicky prompt (farzaa/clicky, MIT,
  `leanring-buddy/CompanionManager.swift`) says to point "whenever pointing would genuinely help ... if they're asking how to do
  something, looking for a menu, trying to find a button" and not "if the user asks a general knowledge question, or the
  conversation has nothing to do with what's on screen", answering with `[POINT:none]`. The heyclicky.com FAQ: "talk is the
  conversation. ask anything, out loud or typed."

### One live check of the real app (OBSERVED, 2026-12-08)
HeyClicky 1.1.7 on this Mac, dark Excalidraw page, question spoken through the laptop speakers while push-to-talk was held:
"Dissect a mechanical wristwatch for me." (The first attempt failed: the earbuds were both input and output, so the app heard
nothing and said so.) After that the owner asked for the recordings to be used instead, so this is the only live sample.
- Medium: frameless 3D on the dark screen, no card, no info card.
- Thinking about 13 s after the question, then Speaking for about 35 s; the case appears with the first sentence.
- Build: the case ring and crystal first, then the dial with hour marks, then the dial **pulls away to the side** (an exploded
  view, not a cut) to show the movement: mainspring barrel, gear train, then the escapement.
- Labels: 5 (Mainspring barrel, Gear train, Escape wheel, Pallet fork, Balance wheel), one every 2 to 4 s, each when its part shows.
- Model group about 27% of the screen width; it turns on its own (edge-on about 8 s after it appears).
- So "dissect" can mean pulling layers apart as well as cutting; ORE's policy accepts either ("opened step by step").

## Public sources (PUBLIC-SOURCE)
- heyclicky.com/changelog, v1.1.1 (Oct 23, 2026): "HeyClicky draws in 2D and 3D", circling, pointing and sketching while it
  talks; "answers appear on cards with photos, and real objects become 3D models you can rotate and click."
- v1.1.7 (Nov 21, 2026): rings, highlights, arrows and lines stay attached to what they point at while the page scrolls;
  "cards, photos, and 3D figures still float in place." A fix "stops curved-shell models from looking dark on the outside".
- v1.0.40: drawings "look hand-drawn, Excalidraw-style". v1.0.31: highlights disappear after 2 s, drawings clear once it stops
  speaking. v1.0.32: walkthrough drawings no longer capped at 3 shapes.
- github.com/farzaa/clicky (MIT): the pointing prompt quoted above and the `[POINT:x,y:label:screenN]` tag, which ORE already uses.
- No public page was found that states how the product chooses 3D versus sketch versus card; the table above is from the
  recordings. Searches: "HeyClicky Clicky draws 3D models cards photos" (no relevant hit beyond the changelog).

## The decision procedure (INFERRED from the above, used in the prompt)
1. Chit-chat, opinions, advice, single facts: talk only.
2. A question about something on the screen: point (cursor, dashed ring or capsule, tag, or an arrow); draw nothing else.
3. Anything physical with parts (machines, devices, circuits, organisms, cells, objects): a 3D model, built big to small with a
   step per beat, 3 or 4 labels when parts are explained.
4. Abstract things (software, maths, flows, comparisons): a 2D hand-drawn sketch, words inside the shapes (the lever-rule chart is
   the only observed 2D answer).
5. Short lists, specs, wiring keys, quizzes: a light info card, after the main picture.
6. A real-world look matters (an organism, a famous object): a photo card beside the model. ORE has no photo mark yet.
7. Backing: none on a dark screen; a light-grey card on a light or busy one. Info and photo cards are always light.

## Clicky vs ORE, per recording

| recording | Clicky | ORE before this change |
|---|---|---|
| crusher | frameless cutaway, 22% wide, built shell then cone, 4 labels over 22 s, rocks fall | white card 33% wide with a model about 5% wide, 6 labels in a 6 s burst (recording 2) |
| gears | plate first, gears one by one, 3 labels | not recorded; the old prompt asked for a window card around every model |
| amoeba | 3D body + photo card + quiz card | the baseline model answered "what is a tardigrade?" with speech only (policy eval) |
| Arduino | 3D boards, chips, motors, wires, battery, wiring-key card | the baseline answered a servo-to-ESP32 wiring question with empty boxes and labels outside them (policy eval) |
| pointing | ring + tag, nothing drawn | baseline pointed correctly when given the screen elements (6 of 6) |
| wristwatch dissect (live check) | frameless, case then dial, dial pulled aside, 5 labels as parts appear | final policy run: frameless 3D in steps with motion, but a closed case (no cut), so the labelled parts sit hidden inside |
| light page | light-grey titled card behind dark models | renderer put no backing behind dark models on light screens and a dark one behind silver ones; now the measured rule |

## What this does not establish
- One recording per case; the rules above are consistent with every frame we have but are not proven for other screens.
- The busy-wallpaper case is one recording (the lever); the 0.35 brightness threshold for "light or busy" is a guess.
- When Clicky chooses a photo card is two examples. ORE cannot draw photos, so the policy does not ask for them.

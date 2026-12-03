# What the real product does (screen recording of a short question, 66 s, owner-supplied)

Observed by looking at frames of a screen recording of the real app answering one spoken question about how a lever
works. The recording itself is not in the repo. Everything below is OBSERVED unless marked INFERRED.

## Notch pill
- A black pill hangs from the physical notch, flush with the top of the screen, a little wider than the notch. Bottom
  corners rounded; the top corners flare outward into the screen edge.
- Left side: the state as a small white word: **Listening**, **Thinking**, **Speaking**.
- Right end: a soft coloured glow in the pill's corner with a tiny glyph on it. Listening: teal glow, a row of small dashes.
  Thinking: purple/magenta glow, three dots. Speaking: orange glow, a small vertical-bar equaliser that moves.
- The pill appears when listening starts and disappears after the answer ends (the last frame has no pill).

## The answer is cards, not a full-screen drawing
- Answer = window-style cards that appear one at a time while the voice speaks. A card has a pale grey-blue title bar with a
  small muted centred title ("balancing lever", "phase diagram"), rounded top corners, and a pale body.
- Card 1 held a small 3D seesaw (lever) with a grey base, a wooden beam, a blue and an orange weight. It tilts and rocks
  (the beam angle changes: balanced, one side down, the other down) while the voice explains. Handwritten labels with
  thin leader lines: "2 units", "Pivot", "1 unit".
- Card 2 appeared to the upper right: a 2D chart drawn with the pen: axes, a lens-shaped curve labelled Liquid and Solid,
  then a blue segment and an orange segment along a horizontal line with labelled points ("2% L", "4% overall", "8% S"),
  and a heading in handwriting ("The lever rule") inside the card. A caption line below the chart with a blue swatch:
  "Liquid: 4/6 = 67%".
- Nothing was drawn on the bare desktop. No step-by-step procedural sketching of the whole answer: the visual is one
  purposeful card per idea. When the answer ends all cards disappear together.
- INFERRED: the model decides whether a question needs voice only, a pointing gesture, or one or more cards.

## Guiding cursor
- A small blue triangle (a "play" glyph) with a fainter smaller grey triangle behind it (a trailing companion). It lands
  in a new card first (card 1 was blank with only the triangle in its middle), then the content draws.
- While a chart draws, the triangle rides the pen tip (it sat at the end of the blue segment, then at the end of the
  orange one) and moves from point to point between labels.
- The ordinary black mouse arrow stays where the user left it.

## What this means for ORE (agreed direction)
1. Notch: replace the plain pill with the observed one (state word left, coloured glow + glyph right, springy grow from
   the notch width, colour change between states).
2. Answers: add a window-style card (title bar, muted title) that can hold a 2D pen drawing, a chart, or a small 3D model
   with labels. The model chooses: voice only, point, or cards. No full-screen procedural drawing by default.
3. Cursor: a blue triangle with a trailing ghost that follows the pen tip and lands in each new card first.

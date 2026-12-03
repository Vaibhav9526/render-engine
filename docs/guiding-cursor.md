# Guiding cursor

<img src="assets/heyclicky-guide/icon-light.svg" width="32" alt="HeyClicky reference logo">

The system draws the usual macOS pointer. The click-through ORE companion springs behind it at an offset of 35 points right and 25 points down. Its blue body stretches through a flight, then settles into a soft triangle. The name pill uses compact monospaced system text.

```text
↖  macOS pointer
   ╲
    ▴  blue companion  ─── curved flight ───►  target ×
                                                  ▴  name
```

- Listening draws four bars from the mic level. Thinking draws three animated dots. Speaking shows a trailing word bubble.
- The timeline gates drawing with a 450 ms first hold, zero hold under 110 points, and `min(0.55, 0.2 + distance / 2400)` seconds otherwise. The drawing guide uses that time budget to fly to the stroke and then tracks its tip.
- Explicit points use the MIT flight timing and a two-control-point cubic with the same raised arc. The companion lands eight points right and 12 down, pulses once on arrival, and streams the target name at 30–60 ms per character. The complete name holds for three seconds and fades over half a second. A return flight aborts when the pointer moves more than 100 points from the return anchor.
- Push-to-talk captures the pointer display first and submits additional available displays as separately numbered images. `[POINT:x,y:label:screenN]` uses coordinates in one image. ORE strips the tag before narration, clamps and scales its coordinates, flips Y, then adds the display origin. Ordinary scene marks still draw on the pointer display’s canvas.

`Sources/ORECursor` owns cursor presentation, flight, spring and label math, and screenshot-tag parsing. It imports only system frameworks. The ORE adapter feeds scheduled ink positions, captured-display mappings, mic levels, and speech events. The spring, dot, and ring styling are local choices informed by the reference.

[MIT Clicky flight mechanics](https://github.com/farzaa/clicky/blob/e71105ce091d71dff4d89cf5d8d37ea1df460961/leanring-buddy/OverlayWindow.swift#L491) · [Public logo provenance](assets/heyclicky-guide/PROVENANCE.md)

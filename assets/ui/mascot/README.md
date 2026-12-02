# Pen Buddy

Place `body.svg` at the bottom, then add one eye layer and one mouth layer above it. Give all three layers the same origin and size when drawing. Each SVG has a transparent 256 × 256 artboard with `viewBox="0 0 256 256"`.

## Anchors

Coordinates are in artboard units from the top-left. All expressions use the same anchors.

| Anchor | Position |
| --- | --- |
| Shared layer origin | (0, 0) |
| Character pivot | (128, 128) |
| Left eye | (106, 108) |
| Right eye | (146, 107) |
| Mouth | (127, 129) |
| Ground under shoes | (128, 225) |

Switch between `eyes-open.svg` and `eyes-closed.svg` to blink. Switch mouth layers independently to animate speech.

## Mouth shapes

| SVG layer | Sound |
| --- | --- |
| `mouth-closed.svg` | silence, m, b, p |
| `mouth-small.svg` | e, i |
| `mouth-wide.svg` | a |
| `mouth-round.svg` | o, u |
| `mouth-smile.svg` | ee |
| `mouth-flat.svg` | f, v |

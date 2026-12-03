# Cursor sprites

The live Metal guide uses the published HeyClicky play glyph as its follower accent. See the [reference asset provenance](../../reference/PROVENANCE.md) for the source and raster export. The sprites below document ORE's original artwork.

All coordinates are measured from the top-left of the artboard, with x increasing to the right and y increasing down. Subtract the hotspot from a screen position to place the sprite.

| Sprite | SVG artboard | Hotspot in points | Hotspot in 2× PNG pixels |
| --- | --- | --- | --- |
| `pointer` | 32 × 32 | (0, 0), arrow tip | (0, 0) |
| `pen` | 32 × 32 | (2, 30), nib point | (4, 60) |
| `follower` | 16 × 16 | (8, 8), dot center | (16, 16) |
| `click-ripple` | 240 × 40 | (20, 20) within each frame | (40, 40) within each frame |

The click ripple has six frames in playback order from left to right and no gutters. Each frame is 40 × 40 points or 80 × 80 pixels. In the 2× PNG, crop frame `i` at `(80 × i, 0)` for `i = 0…5`. The animation starts with a compact ring and ends with its faintest frame, then clears.

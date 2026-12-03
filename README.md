# ORE v2

Clean restart of the Clicky-style drawing assistant. See [the architecture](docs/ARCHITECTURE.md).
The v1 implementation lives on `feat/app-shell`.

## Render a 3D stage

```sh
swift build -c release
.build/release/ore selftest
.build/release/ore snapshot3d Samples/stage3d.json 2.75 /tmp/stage.png '#faf7ee'
.build/release/ore snapshot3d Samples/stage3d.json 2.75 /tmp/stage-dark.png '#191f29'
.build/release/ore snapshot3d Samples/stage3d-engine.json 35 /tmp/engine.png '#faf7ee'
```

`snapshot3d` renders a PNG with Metal without opening a window. Use seconds since stage entry and an
sRGB `#rrggbb` background or `transparent`. Size defaults to 800 × 600. The scene carries a list of parts in
entry order. Each part accepts a `kind` (`box`, `roundedbox`, `cyl`/`cylinder`, `cone`, `frustum`, `tube`,
`sphere`, `hemisphere`, `capsule`, `torus`, `gear`, `spring`, `pipe`, `piston`, `valve`, `vase`),
optional `pos` and `scale` vectors, and `rot` in degrees. Positions are y-up. `mat` defaults to gloss.
Presets include steel, chrome, brass, gold, titanium, aluminium, iron, rubber, glass, water, wood, ceramic,
paper, gloss, soft, matte, metal, glow, plastic and paint. For tinting, use `paint:red`, a bare colour name,
or a separate `color` field. Unknown names keep the nearest defined choice in that chain or use the gloss default.
Explicit hex colours enter the renderer unchanged. Optional `roughness`, `metalness`, `clearcoat`
and `opacity` values use the 0–1 range.

The stage fades in over 0.35 s. Parts begin growing every 0.12 s and each growth lasts 0.65 s.
A 15° tilt and 35° vertical field of view frame the mesh extents while the camera turns.
The 0.7 spin setting is calibrated to about 34 seconds per revolution from the
reference's approximate speed note. Rendering uses room probes, SSAO, an object-only shadow, outlines
and AgX. The live assistant still needs to connect the stage to its timeline. Labels and paper-card
layout are pending.

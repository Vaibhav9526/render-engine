# Studio rendering

![Before and after studio renders of eight catalog assemblies](images/studio-before-after.png)

The comparison uses the default assembly parameters and the same camera, time, and card in each pair. Each image comes from `ore snapshot-agent` at 8 seconds over `#e9edf3`, with `"camera":{"orbit":0}` on the assembly mark to hold the pose. The comparison uses the same crop for both renders of each subject.

## Baseline review

- The turbofan, piston engine, inline-four engine, electric motor, gear train, hydraulic jack, and steam engine had similar gray reflections across several metals. Recesses looked shallow where polished parts met dark housings.
- The lever, pulley, wind turbine, bicycle, suspension bridge, and DNA helix had dark contours that made thin ropes, blades, spokes, and cables read thicker than their geometry.
- The atom, solar system, rocket, and Earth layers had repeated or stepped ground shadows. Suspended parts left high-contrast shadows with visible copies of their silhouettes.
- The microscope, camera, human eye, animal cell, plant cell, and simple circuit showed pale or gray panes and shells over parts that needed to remain legible. Contact points under the microscope and circuit board were unevenly defined.
- The heart and lungs had broad highlights and weak separation where surfaces met. The volcano's flat cutaway bands and the simplified shapes of the organs are authored geometry.

## Techniques and cost

| Technique | Implementation and cost |
| --- | --- |
| Contact shadows | The existing 1024² light depth map feeds a ground mask at one-quarter width and height. Twelve depth samples fade with distance above the ground and at the receiver edge. A four-sample tent filter reconstructs the mask under the parts. Opaque surfaces use 12 PCF taps for direct shadowing. Set `StageRenderer.shadowsEnabled` to false to disable both. |
| Ambient occlusion | The existing depth-derived AO runs at half the output width and height. It uses 12 samples weighted toward nearby creases, a symmetric nine-tap depth-guided blur, and four-tap reconstruction. A depth mismatch fades AO out so contacts do not leave dark fringes on unrelated surfaces. |
| Environment and specular | Four procedural softboxes and the studio floor feed the existing prefiltered radiance and diffuse probes. The 128² radiance cubemap with seven mips and the 16² diffuse cubemap total about 1 MiB of texel storage. They bake once per renderer. GGX and roughness-dependent mip selection spread highlights, with normal derivatives softening undersampled highlights as the camera moves. |
| Translucent materials | Solid parts fill the depth buffer first. Translucent parts are sorted back to front from transformed mesh bounds centers with a stable tie break. They blend against the opaque depth buffer with depth writes off. Glass and water use a single visible interface with different Schlick Fresnel bases, rough reflections, and an angle-dependent tint. The sort is limited to part bounds and does not resolve intersecting transparent surfaces per pixel. |
| Rim and bounce | A cool camera-relative rim uses the surface BRDF with no extra shadow map. A warm lower-hemisphere diffuse bounce and the floor lobe in the probe fill undersides. AO attenuates the fill in contacts. |
| Silhouette antialiasing | Metal resolves four coverage samples per output pixel on supported devices, with two or one as fallbacks. The color and depth samples can stay in tile memory on Apple GPUs. This removes the 2× supersampled color pass and per-part ID outline passes that drew dark lines on each side of a thin part. |
| Tone and compositing | One AgX curve maps lit surfaces into display-linear color. The model, transparent materials, particles, and antialiased edges resolve in a premultiplied RGBA16F texture, eight bytes per output pixel. The final full-size pass encodes sRGB for the ink compositor or blends a standalone render over its requested backdrop. |

## Sections and curved parts

Use `"cutFacing":true` on each enclosing wall that should open. The section passes through the centre of the selected walls’ combined bounds, perpendicular to the camera. Separate moving parts do not shift this plane. A small positive `thick` leaves a hollow wall with a striped rim. A solid shows a hatched section. Leave internal parts whole. An explicit local `clip` or angular `cut` takes precedence. Boolean `cut` still requests a 180° opening. On tight folds the shell builder can halve wall thickness up to five times to keep the surface from inverting.

Use `ovoid` for a tapered volume, `blade` for a thin twisting form and `cushion` for a soft rectangular volume. Specify full `size` along X, Y and Z. Bend is lateral displacement, twist is in degrees and taper is relative. A `sweep` follows 3D `points` from radius `r` to `top` with rounded ends.

## Historical live-frame timing

Timing uses the GPU-inclusive throughput from `ore bench-live` at 8 seconds on an Apple M5. Each value is the median of three runs, alternating the release build of the original baseline (`ac60b13`) and the revised renderer with the same fixture. The benchmark submits 90 frames through the ink compositor and waits for the GPU.

| Fixture | Baseline ms/frame | Revised ms/frame | Change |
| --- | ---: | ---: | ---: |
| Turbofan assembly | 20.92 | 7.41 | −65% |
| Human eye assembly | 22.53 | 6.07 | −73% |
| Suspension bridge assembly | 7.42 | 2.86 | −61% |
| `Samples/turbofan-labelled.jsonl` | 12.14 | 4.18 | −66% |
| `Samples/live-motion-fountain.jsonl` | 5.12 | 1.39 | −73% |

## Verification

Headless checks read the floating-point render target before the display pass. They cover finite premultiplied shading, deterministic rerenders after a time change, transparent ordering with reversed input, and depth rejection of fully occluded transparent parts. Existing tests cover fractional silhouettes and light and dark backdrops.

All 26 assemblies were rendered and reviewed on both builds. The standalone engine was checked over both light and dark backgrounds. Three adjacent headless frames each for the orbiting bridge, the fountain, and the labelled turbofan covered moving cables, water, and blades. Live desktop playback, other GPU families, and fidelity against the original product were outside this headless comparison.

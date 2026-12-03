# Product behaviour (owner's direction, 2026-12-03)

These are requirements from the project owner, in addition to docs/ARCHITECTURE.md and docs/voice-sync-design.md.

1. **It always talks while it sketches.** Whenever a part is being drawn, the narration at that moment is about that part
   (what it is, what it does). One beat per part: the `say` describes the part whose marks follow it.
2. **Cheerful and playful.** The voice, the wording of the answers and the sounds are warm, upbeat and a little playful.
   Pick a cheerful ElevenLabs voice by default (settings can change it); the prompt asks for a friendly, light tone.
3. **Sound and motion are part of the product.** Sound effects (listen, done, pen, whoosh, card, pop) and animations
   (notch, cursor, cards, grow-in) are first-class, not polish. Internal UI/UX follows the reference closely.
4. **3D when asked, or when it helps.** Draw a 3D model when the person asks for one or when a model explains the thing
   better than a sketch; otherwise sketch in 2D.
5. **It looks at the screen.** When the question is about something visible, it uses the screenshot: it points at and
   highlights the real thing (ring, tag, cursor flight) instead of redrawing it.
6. **Spatial context (hold the keys and hover or draw).** While holding Control+Option the person can rest the pointer on
   something, circle it or scribble across it. A trail of paint follows the pointer. On release the question carries:
   the gesture, a screenshot cropped to that spot, and, if Accessibility is allowed, the real element under the pointer
   (role, title, value, app). Module `ORESpatial`. Public changelog: "Point, circle, scribble" and "Screen highlight".
   Highlights fade after about 2 seconds; drawings stay while it speaks and clear when it stops.

Status: 6 is built and tested headless in `ORESpatial` (trail overlay, recorder, element and context probe, crop, question
bundle; see docs/spatial-integration.md); the app shell does not call it yet. 1 to 5 need the agent prompt, sound set and app shell.

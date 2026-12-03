# Voice-over sync: v2 design

Findings from a static review of the reference and an audit of v1 (v1 voice test: first audio 662 ms, 14/14 word events,
so latency was not the problem). v1 failed on timing design, not on speech.

## Rules
1. **No per-word pinning from the model.** Models count words badly. Marks are spread across their line: a stroke starts
   at the line start plus its share, never at "word N". Drop `atWord` from the prompt and ignore it if sent.
2. **Short lines.** One sentence of 6 to 12 words per beat, 8 to 12 beats per answer (v1: up to 30 words, 3 to 6 beats).
3. **Speak early.** Start TTS as soon as the beat's `say` string is complete, before its marks have streamed. Beats arrive
   say first, then marks. Queue lines so speech never waits on a slow mark token.
4. **Plan from measured pace.** Estimate a line's duration from characters per second measured on earlier lines (not a fixed
   2.6 words per second) and plan marks to that. Pace stays in 0.8 to 1.4 (v1 squeezed to 0.10, which made strokes pop in).
   Spare time becomes a rest at the end of the line.
5. **Back to back audio.** Request the next phrase before the current one ends and schedule it on the same audio engine
   timeline with no gap. One continuous stream for prosody where the provider allows it.
6. **One clock.** Audio playback position drives marks, cursor and captions.

## Test
A scripted fake speech provider with uneven word lengths and a late third line; assert strokes begin within 100 ms of
their planned share of the line, pace stays in range, and there is no gap between lines when the next is prefetched.

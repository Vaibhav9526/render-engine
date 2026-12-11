"""Synthesize the licensed local voice stem. Usage: python narration.py <model.onnx> <scratch-dir>."""
import array
from pathlib import Path
import subprocess
import sys
import wave

from piper import PiperVoice, SynthesisConfig

voice = PiperVoice.load(sys.argv[1])
work = Path(sys.argv[2])
rate = 48_000
takes = [
    (.28, 2.80, "Ask your screen. See the answer."),
    (3.55, 5.80, "Use Export in the top right."),
    (7.40, 8.91, "The queue drops at noon."),
    (15.38, 16.85, "The motor drives the shaft."),
    (17.79, 19.36, "The blades turn with the shaft."),
    (20.28, 21.68, "The shroud stays still."),
    (23.14, 24.80, "The lever pivots around the fulcrum."),
]
stem = array.array("h", [0]) * (27 * rate)

for i, (start, end, line) in enumerate(takes):
    source = work / f"take-{i}.wav"
    pcm = work / f"voice-{i}.wav"
    for speed in (1.0, .91, .82, .75, .69, .63):
        with wave.open(str(source), "wb") as output:
            voice.synthesize_wav(line, output, SynthesisConfig(length_scale=speed, noise_scale=.52, noise_w_scale=.55))
        subprocess.run(["afconvert", str(source), str(pcm), "-f", "WAVE", "-d", f"LEI16@{rate}"], check=True)
        with wave.open(str(pcm)) as stream:
            samples = array.array("h", stream.readframes(stream.getnframes()))
        loud = [j for j, sample in enumerate(samples) if abs(sample) > 115]
        samples = samples[max(0, loud[0] - 450):loud[-1] + 720]
        if len(samples) <= round((end - start) * rate):
            break
    else:
        raise ValueError(f"Voice cue exceeds its shot: {line}")
    peak = max(map(abs, samples))
    offset = round(start * rate)
    stem[offset:offset + len(samples)] = array.array("h", (round(s * 22500 / peak) for s in samples))
    print(f"{start:.2f}–{start + len(samples)/rate:.2f}  {line}")

wav = work / "launch-narration.wav"
with wave.open(str(wav), "wb") as output:
    output.setparams((1, 2, rate, 0, "NONE", "not compressed"))
    output.writeframes(stem.tobytes())
assets = Path("docs/media/assets")
assets.mkdir(exist_ok=True)
subprocess.run(["afconvert", str(wav), str(assets / "launch-narration.m4a"),
                "-f", "m4af", "-d", "aac", "-b", "96000"], check=True)

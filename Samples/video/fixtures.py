"""Create original launch-film beats and mix the project's cached ElevenLabs effects."""
import array
import json
import math
from pathlib import Path
import subprocess
import sys
import wave

WORK = Path(sys.argv[1])
WORK.mkdir(parents=True, exist_ok=True)


def mark(kind, **fields):
    return {"do": kind, **fields}


def label(text, x, y, size=36, color="#FCFBF6"):
    return mark("text", text=text, at=[x, y], size=size, color=color)


def scene(name, *beats):
    with (WORK / f"{name}.jsonl").open("w") as output:
        for sentence, marks in beats:
            print(json.dumps({"say": sentence, "marks": marks}), file=output)


scene("point", ("Use Export in the top right.", [
    mark("capsule", rect=[1047, 233, 138, 46], pad=9, color="#3D7CFF", size=4),
]))
scene("chart", ("The step down starts here, at noon.", [
    mark("arrow", pts=[[750, 324], [730, 358], [700, 433]], color="#3D7CFF", size=5),
    label("Queue clears", 775, 280, 30, "#183A83"),
]))
scene("sketch",
      ("Measure the temperature.", [
          mark("circle", at=[364, 513], r=94, color="#8EBAFF", size=4),
          label("Measure", 308, 484),
      ]),
      ("Compare it with the set point.", [
          mark("arrow", pts=[[464, 513], [602, 513]], color="#8EBAFF", size=4),
          mark("circle", at=[706, 513], r=94, color="#8EBAFF", size=4),
          label("Compare", 646, 484),
      ]),
      ("Adjust the fan, then measure again.", [
          mark("arrow", pts=[[806, 513], [944, 513]], color="#8EBAFF", size=4),
          mark("circle", at=[1048, 513], r=94, color="#8EBAFF", size=4),
          label("Adjust", 1000, 484),
          mark("arrow", pts=[[1048, 612], [1010, 670], [866, 714], [708, 724],
                             [548, 714], [408, 670], [364, 612]], color="#8EBAFF", size=4),
      ]))


def part(kind, name, color, pos, step, **fields):
    return {"kind": kind, "name": name, "color": color, "pos": pos,
            "step": step, "mat": "matte", **fields}


dark_blue, pale, blade = "#38598F", "#87ACDE", "#76A9FF"
outline = [[0, -.15], [.19, .04], [.35, .36], [.52, .65], [.57, .92],
           [.47, 1.16], [.27, 1.3], [.01, 1.33], [-.23, 1.23],
           [-.35, 1.01], [-.32, .76], [-.22, .43], [-.14, .14]]
# Smooth the curved blade perimeter while keeping the native planar extrusion.
outline = [
    [
        round(.5 * ((2*b) + (-a+c)*t + (2*a-5*b+4*c-d)*t*t + (-a+3*b-3*c+d)*t*t*t), 5)
        for a, b, c, d in zip(*(outline[(i+j) % len(outline)] for j in (-1, 0, 1, 2)))
    ]
    for i in range(len(outline)) for t in (0, .25, .5, .75)
]
loop = [{"type": "spin", "axis": [0, 0, 1], "period": 2.25}]
parts = [
    part("cyl", "base", dark_blue, [0, .12, -.17], 0, r=.94, h=.24, stretch=[1, 1, .81], bevel=.08),
    part("cyl", "stand", dark_blue, [0, .86, -.27], 0, r=.15, h=1.38, bevel=.03),
    part("cyl", "motor", pale, [0, 1.89, -.25], 0, r=.43, h=.52, axis=[0, 0, 1], bevel=.07),
    part("cyl", "shaft", "#CDDFFF", [0, 1.89, .07], 0, r=.115, h=.32, axis=[0, 0, 1]),
    part("cyl", "hub", "#C6DBFF", [0, 1.89, .23], 0, r=.235, h=.19, axis=[0, 0, 1], bevel=.045, loop=loop),
    part("extrude", "blades", blade, [0, 1.89, .16], 1, points=outline, d=.086,
         around={"n": 3, "axis": [0, 0, 1], "offset": [0, 0, 0]}, loop=loop),
    part("tube", "shroud", pale, [0, 1.89, .07], 2, r=1.49, inner=1.39,
         h=.33, axis=[0, 0, 1], seg=96),
    part("box", "supports", "#52749D", [0, 1.89, -.14], 2,
         size=[.10, 1.13, .13], bevel=.025,
         around={"n": 3, "axis": [0, 0, 1], "offset": [0, .89, 0]}),
]
scene("fan",
      ("The motor turns the rotor.", [
          mark("stage3d", stageID="fan", rect=[350, 132, 740, 630],
               camera={"orbit": .015, "elevation": 14}, parts=parts),
          mark("label3d", stageID="fan", partID="motor", text="Motor"),
      ]),
      ("The blades push air forward.", [
          mark("label3d", stageID="fan", partID="blades", text="Blades"),
      ]),
      ("A fixed shroud surrounds the spinning blades.", [
          mark("label3d", stageID="fan", partID="shroud", text="Shroud"),
      ]))
scene("card", ("Start with the lowest speed that keeps the room comfortable.", [
    mark("card", rect=[470, 363, 500, 241], style="info", text="Fan speed"),
    label("Low   •   Quiet circulation", 522, 449, 31, "#172741"),
    label("High  •   Faster cooling", 522, 510, 31, "#172741"),
]))


def mix():
    # Source files are already licensed project assets. Decode each cue once.
    sounds = Path("Sources/OREApp/Resources/Sounds")
    rate = 48000
    cues = [
        (0.14, "build_pop", .28), (2.88, "cursor_whoosh", .25),
        (3.46, "listen_stop", .43), (5.95, "pen_scratch", .3),
        (7.41, "build_pop", .24), (9.05, "pen_scratch", .33),
        (10.92, "pen_scratch", .33), (12.52, "pen_paper_loop", .23),
        (13.87, "cursor_whoosh", .38), (14.21, "build_pop", .31),
        (16.73, "build_pop", .29), (19.26, "build_pop", .27),
        (19.66, "pen_scratch", .25), (21.80, "card_appear", .37),
        (24.89, "done", .56),
    ]
    tracks = {}
    for _, name, _ in cues:
        if name in tracks:
            continue
        pcm = WORK / f"{name}.wav"
        subprocess.run(["afconvert", str(sounds / f"{name}.mp3"), str(pcm),
                        "-f", "WAVE", "-d", f"LEI16@{rate}", "-c", "1"], check=True)
        with wave.open(str(pcm)) as source:
            assert source.getframerate() == rate and source.getnchannels() == 1
            tracks[name] = array.array("h", source.readframes(source.getnframes()))
    length = 27 * rate
    audio = array.array("f", [0]) * length
    # An original low bed. Deliberately leave the soft attacks room around the ORE cues.
    chords = [(130.81, 196, 261.63), (110, 164.81, 261.63), (98, 146.83, 220), (130.81, 196, 293.66)]
    for index, chord in enumerate(chords):
        begin = int(index * 6.6 * rate)
        for i in range(min(int(7.2 * rate), length - begin)):
            t = i / rate
            envelope = min(1, t / .68, (7.2 - t) / 1.35, (length - begin - i) / rate)
            audio[begin + i] += .010 * envelope * sum(
                math.sin(math.tau * freq * t) + .14 * math.sin(math.tau * 2 * freq * t)
                for freq in chord)
    for start, name, volume in cues:
        offset = round(start * rate)
        samples = tracks[name]
        count = min(len(samples), length - offset)
        if name == "pen_paper_loop":
            count = min(count, int(1.20 * rate))
        for i in range(count):
            fade = min(1, i / 140, (count - i) / 1550)
            audio[offset + i] += samples[i] / 32768 * volume * fade
    voice = Path("docs/media/assets/launch-narration.m4a")
    pcm = WORK / "narration-mix.wav"
    subprocess.run(["afconvert", str(voice), str(pcm), "-f", "WAVE",
                    "-d", f"LEI16@{rate}", "-c", "1"], check=True)
    with wave.open(str(pcm)) as source:
        assert source.getframerate() == rate and source.getnchannels() == 1
        speech = array.array("h", source.readframes(length))
    for i, sample in enumerate(speech):
        audio[i] = audio[i] * .78 + sample / 32768
    peak = max(map(abs, audio))
    assert .025 < peak < .97, peak
    with wave.open(str(WORK / "mix.wav"), "wb") as output:
        output.setparams((1, 2, rate, 0, "NONE", "not compressed"))
        output.writeframes(array.array("h", (int(x * 32767) for x in audio)).tobytes())
    subprocess.run(["afconvert", str(WORK / "mix.wav"), str(WORK / "mix.m4a"),
                    "-f", "m4af", "-d", "aac", "-b", "128000"], check=True)


if "--audio" in sys.argv:
    mix()

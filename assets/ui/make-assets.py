#!/usr/bin/env python3
"""Regenerate ORE's artwork using Python 3 and macOS sips."""

import re
import subprocess
import tempfile
import zlib
from pathlib import Path


ROOT = Path(__file__).resolve().parent
PAPER = "#fbf7ee"
INK = "#1b1b22"
BLUE = "#2d6cdf"
GREEN = "#2a9d6f"
RED = "#e4572e"
YELLOW = "#ffe066"


def svg(width, height, artwork, scale=1):
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width * scale}" '
        f'height="{height * scale}" viewBox="0 0 {width} {height}">\n'
        f"{artwork}\n</svg>\n"
    )


def path(data, fill="none", stroke=None, width=1):
    outline = (
        f' stroke="{stroke}" stroke-width="{width}" stroke-linecap="round" '
        'stroke-linejoin="round"'
        if stroke else ""
    )
    return f'<path d="{data}" fill="{fill}"{outline}/>'


def circle(x, y, radius, fill):
    return f'<circle cx="{x}" cy="{y}" r="{radius}" fill="{fill}"/>'


def place(artwork, x, y, scale=1):
    return f'<g transform="translate({x} {y}) scale({scale})">{artwork}</g>'


def render(scratch, target, source):
    input_file = scratch / "render.svg"
    input_file.write_text(source, encoding="utf-8")
    subprocess.run(
        ["sips", "-s", "format", "png", str(input_file), "--out", str(target)],
        check=True,
        stdout=subprocess.DEVNULL,
    )


# Each menu mark is a path, with an optional stroke width. These use absolute
# SVG moves, lines, cubics and closes, which map directly onto PDF operators.
NIB = "M 2.6 4.1 L 5.4 3.7 L 8.6 6.0 C 9.5 8.4 9.6 10.4 10.5 12.2 L 10.2 12.5 L 6.9 9.5 L 6.3 10.1 L 9.5 13.2 L 9.3 13.5 C 7.3 12.7 5.4 12.5 3.2 11.5 L 1.2 7.7 Z"
IDLE_NIB = "M 4.8 3.5 L 8.6 2.8 L 12.2 5.4 C 13.1 8.7 13.7 11.2 15.0 13.8 L 14.7 14.2 L 9.8 9.7 L 9.0 10.6 L 13.8 15.2 L 13.4 15.6 C 10.9 14.4 8.0 14.0 5.0 12.8 L 2.7 7.9 Z"


def dot(x, y):
    return (
        f"M {x - .72:.2f} {y} C {x - .72:.2f} {y - .95:.2f} "
        f"{x + .72:.2f} {y - .95:.2f} {x + .72:.2f} {y} "
        f"C {x + .72:.2f} {y + .95:.2f} {x - .72:.2f} "
        f"{y + .95:.2f} {x - .72:.2f} {y} Z"
    )


MENU = {
    "idle": [(IDLE_NIB, 0)],
    "listening": [
        (NIB, 0),
        ("M 11 6.6 C 11.9 6.9 12.5 7.5 12.6 8.4", 1.05),
        ("M 11.6 4.5 C 13.3 5 14.5 6.3 14.8 8", 1.05),
        ("M 12.2 2.5 C 14.8 3.1 16.5 5 17 7.4", 1.05),
    ],
    "thinking": [
        (NIB, 0),
        (dot(11.4, 6.5), 0),
        (dot(13.9, 5.5), 0),
        (dot(16.5, 5.1), 0),
    ],
    "speaking": [
        (NIB, 0),
        ("M 10.1 3.4 C 10.3 2.5 11.2 2 12.4 2.1 L 14.7 2.2 "
         "C 16.2 2.3 17 3.3 16.9 4.8 C 16.8 6.1 16 6.9 14.7 6.9 "
         "L 13.2 6.9 L 11.4 8.1 L 11.6 6.7 C 10.6 6.3 10 5.6 10 4.6 Z", 1.05),
        ("M 12.2 4.5 L 14.8 4.5", .9),
    ],
}


def menu_svg(marks):
    return "\n".join(
        path(data, stroke="#000", width=width) if width else path(data, "#000")
        for data, width in marks
    )


def menu_pdf(marks):
    commands = ["q", "1 0 0 -1 0 18 cm", "0 g 0 G", "1 J 1 j"]
    operators = dict(M="m", L="l", C="c", Z="h")
    for data, width in marks:
        if width:
            commands.append(f"{width} w")
        for operator, coordinates in re.findall(r"([MLCZ])([^MLCZ]*)", data):
            commands.append(f"{coordinates.strip()} {operators[operator]}".strip())
        commands.append("S" if width else "f")
    commands.append("Q")
    stream = zlib.compress("\n".join(commands).encode("ascii") + b"\n")
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 18 18] "
        b"/Resources << >> /Contents 4 0 R >>",
        f"<< /Length {len(stream)} /Filter /FlateDecode >>\nstream\n".encode("ascii")
        + stream + b"\nendstream",
    ]
    pdf = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for index, obj in enumerate(objects, start=1):
        offsets.append(len(pdf))
        pdf.extend(f"{index} 0 obj\n".encode("ascii") + obj + b"\nendobj\n")
    xref = len(pdf)
    pdf.extend(b"xref\n0 5\n0000000000 65535 f\r\n")
    for offset in offsets:
        pdf.extend(f"{offset:010d} 00000 n\r\n".encode("ascii"))
    pdf.extend(f"trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode("ascii"))
    return pdf


POINTER = "\n".join([
    path("M 0 0 L 24.2 15.7 Q 25.6 16.7 24 17.5 L 15.7 18.6 L 19.8 26.4 "
         "Q 20.2 27.4 19.3 28 L 15.7 30 Q 14.9 30.5 14.3 29.6 L 10 21.7 "
         "L 4.8 27 Q 3.6 28.2 3.4 26.5 Z", PAPER),
    path("M 2.1 3.4 L 21.8 15.9 L 13 17.3 L 17.9 26.5 L 15.6 27.8 "
         "L 10.4 18.5 L 5 24.1 Z", INK),
    path("M 5.7 8.7 L 6.8 16.9", stroke="#797780", width=1),
])
PEN = "\n".join([
    path("M 2 30 L 4.6 18.3 L 19.5 3.1 Q 23.6 -.5 27.3 2.5 L 30 5.3 "
         "Q 32.5 8.8 29 12.7 L 14 28 Z", INK),
    path("M 5.5 20 L 20.1 3.8 Q 23.6 .8 26.6 3.2 L 29.2 6 "
         "Q 31.1 8.8 28.3 12 L 13.5 27.1 Z", PAPER),
    path("M 9.9 15.7 L 20.8 4.5 Q 23.6 2.1 25.8 4 L 28.4 6.6 "
         "Q 29.8 8.8 27.3 11.4 L 16.2 22.6 Z", BLUE, INK, 1.4),
    path("M 19.3 6.1 L 25.5 12.4 M 11.5 14.1 L 17.7 20.6", stroke=INK, width=1.4),
    path("M 2 30 L 5.5 18.7 L 11 24 L 13.5 27.1 Z", INK),
    path("M 22.1 5.7 Q 23.2 4.8 24.2 5.3", stroke=PAPER, width=1.05),
])
FOLLOWER = "\n".join([
    '<defs><radialGradient id="follower-halo">'
    f'<stop offset="27%" stop-color="{BLUE}" stop-opacity=".53"/>'
    f'<stop offset="100%" stop-color="{BLUE}" stop-opacity="0"/>'
    '</radialGradient></defs>',
    circle(8, 8, 8, "url(#follower-halo)"),
    circle(8, 8, 2.55, BLUE),
])


def ripple_frames():
    for index, (radius, opacity) in enumerate([(4, .95), (6.5, .85), (9, .70), (11.5, .51), (14, .33), (16.5, .15)]):
        center = 20
        a = center - radius
        b = center + radius
        ring = path(
            f"M {center} {a} C {b - radius * .38} {a - .4} {b + .45} {center - radius * .52} {b} {center} "
            f"C {b - .25} {center + radius * .59} {center + radius * .52} {b + .25} {center} {b} "
            f"C {center - radius * .61} {b - .1} {a - .3} {center + radius * .42} {a} {center} "
            f"C {a + .3} {center - radius * .57} {center - radius * .55} {a + .25} {center} {a} Z",
            stroke=BLUE,
            width=2.35 - .15 * index,
        )
        yield f'<g opacity="{opacity}">{ring}</g>'


RIPPLE = list(ripple_frames())
CURSORS = {
    "pointer": (32, 32, POINTER),
    "pen": (32, 32, PEN),
    "follower": (16, 16, FOLLOWER),
    "click-ripple": (240, 40, "\n".join(place(frame, index * 40, 0) for index, frame in enumerate(RIPPLE))),
}


BODY = "\n".join([
    '<ellipse cx="128" cy="227" rx="68" ry="7" fill="#dfd5c3" opacity=".56"/>',
    # Limbs and waving hand.
    path("M 100 175 Q 103 198 95 215 M 153 177 Q 155 198 164 213", stroke=INK, width=7),
    path("M 96 208 Q 85 204 73 215 Q 69 220 73 224 Q 79 228 101 225 Q 106 224 105 218 Q 103 211 96 208 Z", GREEN, INK, 4),
    path("M 162 208 Q 173 204 185 214 Q 191 220 187 224 Q 177 229 158 225 Q 153 224 154 219 Q 155 212 162 208 Z", GREEN, INK, 4),
    path("M 74 220 Q 86 223 102 220 M 157 220 Q 171 224 186 220", stroke=PAPER, width=2),
    path("M 84 128 Q 69 132 65 149 Q 61 158 51 155 M 171 118 Q 186 120 194 107 Q 200 96 199 86", stroke=INK, width=6),
    path("M 51 155 Q 45 159 42 155 Q 42 150 48 148 Q 45 143 48 141 Q 52 140 55 147 Q 58 151 51 155 Z", PAPER, INK, 3.5),
    path("M 197 91 Q 191 88 191 80 L 190 72 Q 192 68 195 74 L 197 78 L 198 66 "
         "Q 201 61 203 67 L 203 77 Q 208 70 211 72 Q 213 74 208 81 Q 215 79 215 83 "
         "Q 211 91 203 93 Z", PAPER, INK, 3.5),
    path("M 221 67 L 228 64 M 217 59 L 222 52", stroke=RED, width=3),
    # Exposed chisel tip and collar.
    path("M 111 171 L 149 171 L 143 200 Q 142 206 137 206 L 119 196 Z", RED, INK, 4.5),
    path("M 113 184 L 145 181 L 143 197 Q 141 205 137 205 L 119 195 Z", INK),
    path("M 119 188 L 130 193", stroke="#796572", width=2.4),
    # Barrel and paper label.
    path("M 90 60 Q 119 54 165 60 Q 176 63 177 76 L 174 159 Q 174 176 161 181 "
         "Q 132 188 101 181 Q 85 178 81 164 L 78 82 Q 77 64 90 60 Z", YELLOW, INK, 5),
    path("M 88 87 Q 125 92 171 84 L 169 142 Q 136 151 85 144 Z", PAPER),
    path("M 86 146 Q 127 151 169 144", stroke=INK, width=2),
    path("M 92 159 Q 93 168 100 170 M 103 175 Q 118 179 128 178", stroke=PAPER, width=3),
    path("M 153 164 L 157 155 M 160 165 L 164 156", stroke="#b98225", width=2),
    # Posted cap, clip and slightly uneven molding lines.
    path("M 85 34 Q 90 24 108 23 Q 135 21 157 25 Q 172 26 175 39 L 178 65 "
         "Q 177 73 169 75 Q 127 82 82 73 Q 76 71 77 65 L 80 47 Q 81 40 85 34 Z", BLUE, INK, 5),
    path("M 84 58 Q 127 65 174 57 M 83 65 Q 111 71 132 68", stroke=INK, width=2.5),
    path("M 89 39 Q 95 30 113 30 M 120 30 L 128 30", stroke="#a8c5fc", width=3),
    path("M 150 30 Q 158 28 162 33 L 165 57 Q 164 62 160 62 L 153 61 Z", GREEN, INK, 3),
    path("M 155 35 L 158 51", stroke="#b3e5c9", width=2),
    path("M 95 119 Q 99 117 104 120 M 150 120 Q 155 117 160 119", stroke=RED, width=2.8),
])


EYES = {
    "open": "\n".join([
        path("M 106 100 C 111 100 112 114 106 115 C 100 115 100 101 106 100 Z", INK),
        path("M 146 99 C 152 99 152 113 147 114 C 141 115 140 101 146 99 Z", INK),
        circle(107.5, 103.8, 1.35, PAPER),
        circle(147.7, 102.8, 1.35, PAPER),
    ]),
    "closed": "\n".join([
        path("M 99 108 Q 105 114 113 108 M 139 107 Q 145 113 153 106", stroke=INK, width=3.2),
    ]),
}
MOUTHS = {
    "closed": path("M 116 129 Q 125 131 136 128", stroke=INK, width=3),
    "small": path("M 120 127 Q 126 123 133 126 Q 134 132 127 134 Q 120 134 120 127 Z", INK),
    "wide": "\n".join([
        path("M 113 123 Q 126 121 140 123 Q 137 140 126 140 Q 117 139 113 123 Z", INK),
        path("M 120 136 Q 126 131 133 136 Q 127 140 120 136 Z", RED),
    ]),
    "round": "\n".join([
        path("M 127 120 C 138 120 137 138 127 139 C 116 139 116 121 127 120 Z", INK),
        path("M 124 135 Q 127 132 131 135", stroke=RED, width=1.7),
    ]),
    "smile": "\n".join([
        path("M 111 126 Q 125 129 141 124 Q 135 137 124 136 Q 116 135 111 126 Z", INK),
        path("M 116 128 Q 127 130 136 127 Q 133 131 126 132 Q 120 132 116 128 Z", PAPER),
    ]),
    "flat": "\n".join([
        path("M 114 127 Q 125 123 138 125 L 138 131 Q 126 136 114 131 Z", INK),
        path("M 117 127 Q 126 125 135 127 L 134 129 Q 125 130 117 129 Z", PAPER),
    ]),
}


def write_menubar(scratch):
    for name, marks in MENU.items():
        base = ROOT / "menubar"
        (base / f"{name}.pdf").write_bytes(menu_pdf(marks))
        for scale in (1, 2):
            render(scratch, base / f"{name}@{scale}x.png", svg(18, 18, menu_svg(marks), scale))


def write_cursors(scratch):
    for name, (width, height, artwork) in CURSORS.items():
        base = ROOT / "cursor"
        (base / f"{name}.svg").write_text(svg(width, height, artwork), encoding="utf-8")
        render(scratch, base / f"{name}@2x.png", svg(width, height, artwork, 2))


def write_mascot():
    layers = {"body": BODY}
    layers.update({f"eyes-{name}": artwork for name, artwork in EYES.items()})
    layers.update({f"mouth-{name}": artwork for name, artwork in MOUTHS.items()})
    for name, artwork in layers.items():
        (ROOT / "mascot" / f"{name}.svg").write_text(svg(256, 256, artwork), encoding="utf-8")


def label(x, y, value, size=14, color=INK, weight=400):
    return (
        f'<text x="{x}" y="{y}" font-family="Helvetica" font-size="{size}" '
        f'font-weight="{weight}" fill="{color}">{value}</text>'
    )


def preview():
    page = [
        f'<rect width="960" height="704" fill="{PAPER}"/>',
        path("M 35 97 Q 470 96 925 97 M 35 333 Q 470 331 925 333", stroke="#ded2be"),
        label(35, 46, "ORE", 32, INK, 700),
        label(35, 71, "Menu bar, cursors, and Pen Buddy", 15, "#5c5450"),
        path("M 35 53 Q 66 54 102 52", stroke=BLUE, width=2.5),
        label(35, 127, "Menu bar", 17, INK, 700),
        label(35, 149, "1× and 2× exports at native pixel size", 12, "#5c5450"),
        label(450, 127, "Cursors", 17, INK, 700),
        label(450, 149, "Pointer, pen, and follower at 2×", 12, "#5c5450"),
        label(450, 232, "Click ripple · 6 frames at 2×", 12, "#5c5450"),
        label(35, 366, "Pen Buddy", 17, INK, 700),
        label(35, 388, "Mouth shapes and blink", 12, "#5c5450"),
    ]
    for index, (name, marks) in enumerate(MENU.items()):
        x = 35 + index * 107
        artwork = menu_svg(marks)
        page.extend([place(artwork, x + 3, 212), place(artwork, x, 162, 2), label(x, 250, name)])

    for x, y, art, name in [
        (450, 154, POINTER, "pointer"),
        (610, 154, PEN, "pen"),
        (766, 168, FOLLOWER, "follower"),
    ]:
        page.extend([place(art, x, y, 2), label(x + 69, 189, name)])
    page.append(place(CURSORS["click-ripple"][2], 450, 239, 2))

    page.extend([
        place(BODY + EYES["open"] + MOUTHS["smile"], 25, 401),
        label(117, 664, "smile · 1×", 13),
    ])
    for index, (name, eyes, mouth) in enumerate([
        ("closed", "open", "closed"),
        ("small", "open", "small"),
        ("wide", "open", "wide"),
        ("round", "open", "round"),
        ("smile + blink", "closed", "smile"),
        ("flat", "open", "flat"),
    ]):
        x = 330 + (index % 3) * 200
        y = 390 + (index // 3) * 140
        page.extend([
            place(BODY + EYES[eyes] + MOUTHS[mouth], x, y, .5),
            label(x + 103, y + 74, name, 13),
        ])
    return svg(960, 704, "\n".join(page))


def main():
    for directory in ("menubar", "cursor", "mascot"):
        (ROOT / directory).mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as directory:
        scratch = Path(directory)
        write_menubar(scratch)
        write_cursors(scratch)
        write_mascot()
        render(scratch, ROOT / "preview.png", preview())


if __name__ == "__main__":
    main()

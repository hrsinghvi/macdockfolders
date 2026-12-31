#!/usr/bin/env python3
"""Draws the layers of Resources/Nest.icon: a bird's nest with three eggs."""
import math
import random
from pathlib import Path

random.seed(7)
out = Path(__file__).parent.parent / "Resources/Nest.icon/Assets"
CX, RIM, RX, RY, DEPTH = 512, 548, 352, 92, 300


def save(name, body):
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">{body}</svg>\n'
    (out / f"{name}.svg").write_text(svg)


def strand(points, color, width):
    """A smooth line through the points."""
    d = f"M{points[0][0]:.0f} {points[0][1]:.0f}"
    for i in range(len(points) - 1):
        p0, p1 = points[max(i - 1, 0)], points[i]
        p2, p3 = points[i + 1], points[min(i + 2, len(points) - 1)]
        a = (p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6)
        b = (p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6)
        d += f"C{a[0]:.0f} {a[1]:.0f} {b[0]:.0f} {b[1]:.0f} {p2[0]:.0f} {p2[1]:.0f}"
    return (
        f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{width}" '
        'stroke-linecap="round"/>'
    )


def on_bowl(across, down):
    """across: -1...1 from left to right, down: 0 at the rim to 1 at the bottom."""
    half = RX * math.sqrt(max(0, 1 - (down * 0.93) ** 2.4))
    x = CX + half * across
    sag = RY * (1 - down * 0.35) * math.sqrt(max(0, 1 - across**2))
    return x, RIM + sag + down * (DEPTH - RY * 0.65)


def bowl(colors, count, width):
    lines = []
    for i in range(count):
        down = (i + 0.5) / count
        tilt = random.uniform(-0.07, 0.07)
        a, b = random.uniform(-1, -0.95), random.uniform(0.95, 1)
        steps = [a + (b - a) * k / 6 for k in range(7)]
        points = [on_bowl(s, min(1, max(0, down + tilt * s))) for s in steps]
        lines.append(strand(points, colors[i % len(colors)], width))
    return "".join(lines)


save(
    "back",
    f'<ellipse cx="{CX}" cy="{RIM}" rx="{RX}" ry="{RY}" fill="#4a2a14"/>'
    + strand(
        [(CX - RX * math.cos(t), RIM - RY * math.sin(t)) for t in [k * math.pi / 8 for k in range(9)]],
        "#8a5a2e",
        34,
    ),
)


def egg(x, y, tilt, color):
    return (
        f'<path transform="translate({x} {y}) rotate({tilt})" fill="{color}" '
        'd="M0-172C71-172 120-71 120 14C120 90 67 140 0 140C-67 140-120 90-120 14C-120-71-71-172 0-172Z"/>'
    )


save("egg-middle", egg(512, 448, 0, "#ffffff"))
save("eggs", egg(346, 520, -14, "#ff9d8c") + egg(678, 520, 14, "#ffd257"))

outline = [on_bowl(-1 + k / 10, 0) for k in range(21)]
left = [on_bowl(-1, k / 12) for k in range(13)]
right = [on_bowl(1, k / 12) for k in range(12, -1, -1)]
shape = "M" + "L".join(f"{x:.0f} {y:.0f}" for x, y in left + right + outline[::-1]) + "Z"
save("bowl", f'<path d="{shape}" fill="#6b3f1d" stroke="#6b3f1d" stroke-width="30" stroke-linejoin="round"/>')

save("weave", bowl(["#a8703a", "#d79a55", "#8b5829", "#c48545", "#e8b571"], 12, 29))

strays = [
    ([(122, 596), (270, 642), (430, 690), (590, 690)], "#e8b571"),
    ([(904, 578), (760, 650), (610, 726), (430, 752)], "#b57a3f"),
    ([(140, 498), (200, 578), (310, 640), (440, 652)], "#c48545"),
    ([(884, 484), (826, 570), (716, 634), (580, 650)], "#f0c583"),
    ([(290, 810), (420, 806), (570, 772), (720, 700)], "#d79a55"),
]
save("twigs", "".join(strand(points, color, 27) for points, color in strays))

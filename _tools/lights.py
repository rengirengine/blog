"""The day-and-night switch: five 64x48 frames, day to night, in one strip.

    python3 lights.py preview.png [scale]   an enlarged preview of the strip
    python3 lights.py                       writes assets/icons/lights.png

The frames are painted back to front in layers: sky, stars, moon, sun,
clouds, mountains, the far hill and its trees, the lake, the near hill and
its tree, the house, and the light from its window.
"""
import base64
import os
import struct
import sys
import zlib

W, H, N = 64, 48, 5   # frame size and count: day, late afternoon, sunset, dusk, night

SKY = [("#39f", "#5af", "#7cf", "#9df", "#bef"),
       ("#58b", "#89b", "#9da2a8", "#eb9", "#fa7"),
       ("#2a2f35", "#41464c", "#696e74", "#e68", "#f94"),
       ("#06080b", "#14191f", "#272c32", "#373c42", "#4c5157"),
       ("#020407", "#131518", "#171c22", "#1f242a", "#282d33")]
SKY_EDGES = (0, 6, 11, 16, 21, H)    # rows where the bands start

COLOURS = {
    "snow":      ["#fff", "#ffe3cf", "#ffc09a", "#666b71", "#5a6067"],
    "snowshade": ["#cfdff2", "#cfc3cb", "#a2606a", "#42474d", "#34393f"],
    "rock":      ["#a9c1de", "#c9b3b4", "#d9604f", "#373c42", "#24292f"],
    "rockshade": ["#7f9cc4", "#7d8aa3", "#4b3d46", "#1f242a", "#14191f"],
    "back":      ["#393", "#373", "#282d33", "#14191f", "#0a0c0f"],
    "backtop":   ["#5b5", "#594", "#634", "#24292f", "#171c22"],
    "front":     ["#6c3", "#5a3", "#232", "#111316", "#010"],
    "fronttop":  ["#9e5", "#8c5", "#353", "#1f242a", "#121"],
    "furrow":    ["#5b2", "#492", "#121", "#0a0c0f", "#020407"],
    "tree":      ["#253", "#243", "#1b2024", "#0a0c0f", "#020407"],
    "treelight": ["#485", "#465", "#3a3f3c", "#1f242a", "#111316"],
    "roof":      ["#c33", "#b33", "#822", "#181d23", "#0a0c0f"],
    "eave":      ["#922", "#822", "#511", "#0a0c0f", "#100"],
    "wall":      ["#ffc", "#fdb", "#c87", "#353a40", "#21262c"],
    "shade":     ["#cc9", "#ca8", "#954", "#24292f", "#131518"],
    "glass":     ["#39c", "#69c", "#fc3", "#fc3", "#fc3"],
    "door":      ["#963", "#853", "#532", "#15171a", "#030508"],
    "glow":      [None, None, "#653", "#542", "#431"],
    "cloud":     ["#fff", "#fed", "#fbc", "#4c5157", None],
    "cloudlow":  ["#cef", "#edb", "#e8a", "#373c42", None],
}

SUN = [(44, 6, "#ff6", "#fc0"), (44, 11, "#fe5", "#f90"), (45, 19, "#fc3", "#f60"), None, None]
MOON = [None, None, None, (40, 3, "#998", "#776"), (40, 3, "#ffc", "#cc9")]
STARS = [(3, 3), (12, 6), (18, 2), (9, 12), (30, 4), (34, 10),
         (52, 3), (60, 7), (57, 2), (47, 9), (15, 14), (62, 14)]

# the contours: the top row of the mountains and of each hill, by column
RIDGE = [22, 21, 21, 20, 18, 17, 16, 17, 18, 19, 19, 20, 21, 23, 21, 19,
         18, 18, 15, 14, 12, 11, 11, 8, 7, 8, 10, 11, 13, 14, 16, 17,
         19, 20, 20, 19, 18, 18, 16, 17, 18, 19, 22, 23, 23, 24, 23, 23,
         21, 21, 19, 17, 16, 15, 14, 14, 12, 14, 14, 15, 15, 16, 17, 19]
BACK = [28, 28, 27, 27, 27, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26,
        27, 27, 27, 27, 28, 28, 28, 28, 28, 29, 29, 29, 29, 29, 29, 29,
        29, 29, 29, 29, 29, 29, 29, 30, 30, 30, 30, 30, 31, 31, 31, 31,
        32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 31, 31, 31, 30, 30, 30]
FRONT = [42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42, 42,
         42, 43, 43, 43, 43, 43, 43, 43, 43, 42, 42, 42, 42, 42, 41, 41,
         41, 40, 40, 40, 39, 39, 38, 38, 37, 37, 36, 36, 36, 35, 35, 35,
         34, 34, 34, 34, 34, 34, 35, 35, 35, 35, 36, 36, 36, 37, 37, 38]

# each peak's column and row, and the last column that belongs to it
PEAKS = [(6, 16, 13), (24, 7, 33), (38, 16, 45), (56, 12, 63)]
LIGHT = 41   # the column the sunlight and the moonlight come from
SNOW_LINE = 14

TREE = [
    "..l..",
    ".ltt.",
    "..t..",
    ".ltt.",
    "ltttt",
    "..t..",
]
BACK_TREES, FRONT_TREES = (2, 8, 29, 57), (34,)   # the columns where the trees start

HOUSE = [  # it stands on the near hill, which peaks at y = 34
    ".......cc..",
    ".....r.cc..",
    "....rrrcc..",
    "...rrrrrc..",
    "..rrrrrrr..",
    ".rrrrrrrrr.",
    "eeeeeeeeeee",
    ".sssssssss.",
    ".wggwwwddw.",
    ".wggwwwddw.",
    ".wwwwwwddw.",
]
HOUSE_AT = (44, 24)
HOUSE_KEY = {"r": "roof", "c": "eave", "e": "eave", "s": "shade",
             "w": "wall", "g": "glass", "d": "door"}

CLOUD = [
    "...##....",
    ".#######.",
    "ooooooooo",
]
CLOUDS_AT = [(2, 4), (52, 5)]

DISC = [
    "..xxx..",
    ".xxxxx.",
    "xxxxxxx",
    "xxxxxxx",
    "xxxxxxx",
    ".xxxxx.",
    "..xxx..",
]

CRESCENT = [  # the lit part 'x' and its inner edge 'e'
    "..xxx..",
    ".xxe...",
    "xxe....",
    "xxe....",
    "xxe....",
    ".xxe...",
    "..xxx..",
]


def cells(rows):
    """(character, column, row) for every character of a little drawing."""
    return [(ch, i, j) for j, row in enumerate(rows) for i, ch in enumerate(row)]


def layers(k):
    """The frame's layers, back to front, each a list of (x, y, colour)."""
    out = []

    def colour(name):
        return COLOURS[name][k]

    sky = []
    for b in range(5):
        for y in range(SKY_EDGES[b], SKY_EDGES[b + 1]):
            for x in range(W):
                # the last row of a band has every other pixel from the next one
                mixed = b < 4 and y == SKY_EDGES[b + 1] - 1 and (x + y) % 2 == 0
                sky.append((x, y, SKY[k][b + mixed]))
    out.append(sky)

    # at dusk only every third star is out, and none is white yet
    out.append([(x, y, "#fff" if k == 4 and i % 2 else "#989da3")
                for i, (x, y) in enumerate(STARS) if k == 4 or (k == 3 and i % 3 == 0)])

    if MOON[k]:
        mx, my, lit, edge = MOON[k]
        out.append([(mx + i, my + j, lit if ch == "x" else edge)
                    for ch, i, j in cells(CRESCENT) if ch in "xe"])

    if SUN[k]:
        cx, cy, core, rim = SUN[k]
        sun = []
        for ch, i, j in cells(DISC):
            if ch == "x":
                edge = j in (0, 6) or i in (0, 6) or (j in (1, 5) and i in (1, 5))
                sun.append((cx - 3 + i, cy - 3 + j, rim if edge else core))
        out.append(sun)

    if colour("cloud"):
        out.append([(x0 + i, y0 + j, colour("cloud" if ch == "#" else "cloudlow"))
                    for x0, y0 in CLOUDS_AT for ch, i, j in cells(CLOUD) if ch != "."])

    # A peak is lit on the side of the light. The edge of the shade moves out
    # as it runs down, in a zigzag; the snow ends in a jagged line.
    mountains = []
    for x in range(W):
        px, py, _last = next(peak for peak in PEAKS if x <= peak[2])
        for y in range(RIDGE[x], BACK[x]):
            edge = (y - py) * 0.3 + y // 2 % 3 - 1
            lit = x > px - edge if px < LIGHT else x < px + edge
            snow = y < SNOW_LINE + x % 3 - (not lit)
            name = ("snow" if snow else "rock") + ("" if lit else "shade")
            mountains.append((x, y, colour(name)))
    out.append(mountains)

    def hill(contour, name):
        return [(x, y, colour(name + ("top" if y == contour[x] else "")))
                for x in range(W) for y in range(contour[x], H)]

    def trees(columns, contour):   # the foot stands in the top row of the hill
        return [(x0 + i, contour[x0 + 2] - 5 + j, colour("treelight" if ch == "l" else "tree"))
                for x0 in columns for ch, i, j in cells(TREE) if ch != "."]

    out += [hill(BACK, "back"), trees(BACK_TREES, BACK)]

    # The lake, an ellipse 34 wide and 5 high; the near hill covers its right
    # end. The low sun and the moon glitter on it; the ripples have the sky's
    # colours.
    lake = []
    for y in range(33, 40):
        for x in range(35):
            if ((x - 17) / 17) ** 2 + ((y - 36) / 2.7) ** 2 < 1:
                if k == 2 and 25 <= x <= 29 and (x + y) % 2:
                    c = "#fc3"
                elif k == 4 and 24 <= x <= 25 and y % 2:
                    c = "#cc9"
                else:
                    c = SKY[k][4 if (x * 2 + y * 7) % 11 < 3 else 2]
                lake.append((x, y, c))
    out.append(lake)

    furrows = [(x, y, colour("furrow")) for x in range(W) for y in range(FRONT[x] + 1, H)
               if (x * 3 + y * 5) % 11 == 0]
    out += [hill(FRONT, "front"), furrows, trees(FRONT_TREES, FRONT)]

    x0, y0 = HOUSE_AT
    out.append([(x0 + i, y0 + j, colour(HOUSE_KEY[ch]))
                for ch, i, j in cells(HOUSE) if ch in HOUSE_KEY])

    if colour("glow"):   # from sunset on the window lights the grass in front of it
        out.append([(x0 + i, y0 + len(HOUSE) + j, colour("glow"))
                    for j in range(2) for i in range(4 + j) if (i + j) % 2 == 0])
    return out


def flat(k):
    img = [[None] * W for _ in range(H)]
    for layer in layers(k):
        for x, y, c in layer:
            if 0 <= x < W and 0 <= y < H:
                img[y][x] = c
    return img


def rgb(colour):
    """'#abc' or '#aabbcc' as three bytes; magenta shows a pixel left unpainted."""
    digits = (colour or "#f0f")[1:]
    return bytes.fromhex(digits if len(digits) == 6 else "".join(d * 2 for d in digits))


def png(width, height, rows, palette=()):
    """A PNG written by hand. The rows hold RGB bytes, or with a palette its indices."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    header = struct.pack(">IIBBBBB", width, height, 8, 3 if palette else 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + (chunk(b"PLTE", b"".join(palette)) if palette else b"")
            + chunk(b"IDAT", zlib.compress(b"".join(b"\0" + row for row in rows)))
            + chunk(b"IEND", b""))


def strip():
    """The strip as a PNG data URI, its colours in a palette."""
    frames = [flat(k) for k in range(N)]
    rows = [[rgb(c) for img in frames for c in img[y]] for y in range(H)]
    palette = list(dict.fromkeys(c for row in rows for c in row))
    index = {c: i for i, c in enumerate(palette)}
    image = png(W * N, H, [bytes(index[c] for c in row) for row in rows], palette)
    return "data:image/png;base64," + base64.b64encode(image).decode()


def preview(path, scale=8):
    """An enlarged preview of the strip, frames side by side on grey."""
    gap = scale // 4 or 1
    frames = [flat(k) for k in range(N)]
    rows = []
    for y in range(H):
        row = (b"\x88" * 3 * gap).join(b"".join(rgb(c) * scale for c in img[y]) for img in frames)
        rows += [row] * scale
    with open(path, "wb") as f:
        f.write(png((W * scale + gap) * N - gap, H * scale, rows))


if __name__ == "__main__":
    if len(sys.argv) > 1:
        preview(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 8)
    else:
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        with open(os.path.join(root, "assets", "icons", "lights.png"), "wb") as f:
            f.write(base64.b64decode(strip().partition(",")[2]))

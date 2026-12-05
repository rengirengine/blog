"""Pixel art for the day/night switch on the blog: a house on a hill, drawn
at five times of day and stored as one horizontal strip of frames.

    python3 lights.py                    prints the --icon-lights line for style.css
    python3 lights.py preview.png [8]    writes an enlarged PNG (needs Pillow)

The frames are painted from back to front in layers (sky, stars, moon,
sun, cloud, hills, house). The SVG is drawn in the same order, so no shape
needs holes for what lies in front of it, and the paths stay short.
"""
import sys

W, H, N = 32, 24, 5   # frame size and count: noon, late afternoon, sunset, dusk, night

SKY = [("#39f", "#5af", "#7cf", "#9df", "#bef"),
       ("#58b", "#89b", "#b9a", "#eb9", "#fa7"),
       ("#326", "#538", "#959", "#e68", "#f94"),
       ("#102", "#213", "#325", "#436", "#647"),
       ("#002", "#113", "#214", "#315", "#416")]
SKY_EDGES = (0, 4, 8, 11, 14, H)    # first row of each sky band, then the height

COLOURS = {
    "back":     ["#393", "#373", "#423", "#213", "#102"],
    "backtop":  ["#5b5", "#594", "#634", "#324", "#213"],
    "front":    ["#6c3", "#5a3", "#232", "#112", "#010"],
    "fronttop": ["#9e5", "#8c5", "#353", "#223", "#121"],
    "roof":     ["#c33", "#b33", "#822", "#312", "#201"],
    "eave":     ["#922", "#822", "#511", "#201", "#100"],
    "wall":     ["#ffc", "#fdb", "#c87", "#435", "#224"],
    "shade":    ["#cc9", "#ca8", "#954", "#324", "#113"],
    "glass":    ["#39c", "#69c", "#fc3", "#fc3", "#fc3"],
    "door":     ["#963", "#853", "#532", "#212", "#101"],
    "cloud":    ["#fff", "#fed", "#fbc", "#647", None],
    "cloudlow": ["#cef", "#edb", "#e8a", "#436", None],
}

SUN = [(10, 5, "#ff6", "#fc0"), (12, 9, "#fe5", "#f90"), (16, 14, "#fc3", "#f60"), None, None]
MOON = [None, None, None, (6, 4, "#998", "#776"), (6, 4, "#ffc", "#cc9")]
STARS = [
    [], [], [],
    [(14, 2, "#99c"), (26, 3, "#99c"), (2, 10, "#669")],
    [(14, 2, "#fff"), (26, 3, "#fff"), (2, 10, "#ccf"), (19, 6, "#ccf"),
     (30, 9, "#ccf"), (11, 9, "#99c"), (23, 1, "#99c"), (17, 11, "#99c")],
]
SPARKLE = [None, None, None, None, (30, 1)]   # the twinkling star, drawn with a faint cross

BACK = [15, 14, 13, 13, 12, 12, 12, 12, 12, 12, 12, 13, 13, 14, 14, 15,
        15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 24, 24, 24, 24, 24, 24]
FRONT = [21] * 6 + [20] * 5 + [19] * 3 + [18] * 3 + [17] * 15

HOUSE = [  # bottom row at y = 16, directly on the front hill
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
HOUSE_AT = (19, 6)
HOUSE_KEY = {"r": "roof", "c": "eave", "e": "eave", "s": "shade",
             "w": "wall", "g": "glass", "d": "door"}

CLOUD = [
    "....##....",
    "..######..",
    ".#########",
    "oooooooooo",
]
CLOUD_AT = (19, 1)

DISC = [
    "..xxx..",
    ".xxxxx.",
    "xxxxxxx",
    "xxxxxxx",
    "xxxxxxx",
    ".xxxxx.",
    "..xxx..",
]

CRESCENT = [  # 'x' is the lit surface, 'e' the darker inner edge
    "..xxx..",
    ".xxe...",
    "xxe....",
    "xxe....",
    "xxe....",
    ".xxe...",
    "..xxx..",
]


def layers(k):
    """Layers of frame k in painting order, each a list of (x, y, colour)."""
    out = []

    sky = []
    for b in range(5):
        for y in range(SKY_EDGES[b], SKY_EDGES[b + 1]):
            for x in range(W):
                sky.append((x, y, SKY[k][b]))
    out.append(sky)

    stars = list(STARS[k])
    if SPARKLE[k]:
        sx, sy = SPARKLE[k]
        stars.append((sx, sy, "#fff"))
        stars += [(sx + dx, sy + dy, "#66c") for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))]
    out.append(stars)

    moon = []
    if MOON[k]:
        mx, my, lit, edge = MOON[k]
        for j, row in enumerate(CRESCENT):
            for i, ch in enumerate(row):
                if ch in "xe":
                    moon.append((mx + i, my + j, lit if ch == "x" else edge))
    out.append(moon)

    sun = []
    if SUN[k]:
        cx, cy, core, rim = SUN[k]
        for j, row in enumerate(DISC):
            for i, ch in enumerate(row):
                if ch == "x":
                    edge = j in (0, 6) or i in (0, 6) or (j in (1, 5) and i in (1, 5))
                    sun.append((cx - 3 + i, cy - 3 + j, rim if edge else core))
    out.append(sun)

    cloud = []
    if COLOURS["cloud"][k]:
        x0, y0 = CLOUD_AT
        for j, row in enumerate(CLOUD):
            for i, ch in enumerate(row):
                if ch != ".":
                    cloud.append((x0 + i, y0 + j,
                                  COLOURS["cloud" if ch == "#" else "cloudlow"][k]))
    out.append(cloud)

    for contour, name, below in ((BACK, "back", FRONT), (FRONT, "front", [H] * W)):
        hill = []
        for x in range(W):
            for y in range(contour[x], below[x]):   # the next hill would cover the rest
                hill.append((x, y, COLOURS[name + ("top" if y == contour[x] else "")][k]))
        out.append(hill)

    house = []
    x0, y0 = HOUSE_AT
    for j, row in enumerate(HOUSE):
        for i, ch in enumerate(row):
            if ch in HOUSE_KEY:
                house.append((x0 + i, y0 + j, COLOURS[HOUSE_KEY[ch]][k]))
    out.append(house)
    return out


def flat(k):
    img = [[None] * W for _ in range(H)]
    for layer in layers(k):
        for x, y, c in layer:
            if 0 <= x < W and 0 <= y < H:
                img[y][x] = c
    return img


def runs(points):
    """Join neighbouring pixels of one colour into runs (x, y, width, colour)."""
    pts = sorted(set(points), key=lambda p: (p[2], p[1], p[0]))
    out = []
    for x, y, c in pts:
        if out and out[-1][3] == c and out[-1][1] == y and out[-1][0] + out[-1][2] == x:
            out[-1] = (out[-1][0], y, out[-1][2] + 1, c)
        else:
            out.append((x, y, 1, c))
    return out


def rects(rs):
    """Merge runs with equal x and width on consecutive rows into rectangles."""
    out = []
    for x, y, w in sorted(rs, key=lambda r: (r[1], r[0])):
        for i, (rx, ry, rw, rh) in enumerate(out):
            if rx == x and rw == w and ry + rh == y:
                out[i] = (rx, ry, rw, rh + 1)
                break
        else:
            out.append((x, y, w, 1))
    return out


def svg():
    """The strip as an SVG: one path per layer and colour, covering all five frames."""
    per_layer = [[] for _ in layers(0)]
    for k in range(N):
        for n, layer in enumerate(layers(k)):
            per_layer[n] += [(x + k * W, y, c) for x, y, c in layer if 0 <= x < W and 0 <= y < H]
    paths = []
    for layer in per_layer:
        by_colour = {}
        for x, y, w, c in runs(layer):
            by_colour.setdefault(c, []).append((x, y, w))
        for c, rs in by_colour.items():
            d, px, py = [], None, None
            for x, y, w, h in sorted(rects(rs), key=lambda r: (r[1], r[0])):
                d.append((f"M{x} {y}" if px is None else f"m{x - px} {y - py}") + f"h{w}v{h}h-{w}z")
                px, py = x, y
            paths.append(f"<path fill='{c}' d='{''.join(d)}'/>")
    doc = (f"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 {W * N} {H}' "
           f"shape-rendering='crispEdges'>{''.join(paths)}</svg>")
    return doc.replace("#", "%23").replace("<", "%3C").replace(">", "%3E")


def preview(path, scale=8):
    from PIL import Image
    gap = scale // 4 or 1
    im = Image.new("RGB", ((W * scale + gap) * N - gap, H * scale), "#888")
    for k in range(N):
        img = flat(k)
        for y in range(H):
            for x in range(W):
                c = img[y][x] or "#f0f"
                rgb = tuple(int(ch * 2, 16) for ch in c[1:])
                for dy in range(scale):
                    for dx in range(scale):
                        im.putpixel((k * (W * scale + gap) + x * scale + dx, y * scale + dy), rgb)
    im.save(path)


if __name__ == "__main__":
    if len(sys.argv) > 1:
        preview(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 8)
    else:
        print(f'  --icon-lights: url("data:image/svg+xml,{svg()}");')

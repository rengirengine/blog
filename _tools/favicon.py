"""The favicon set: a well-loved beige desktop PC running Windows XP, in pixels.

    python3 favicon.py                    writes the icon files into assets/favicons
    python3 favicon.py some/folder        writes them into some/folder instead
    python3 favicon.py --preview out.png  an enlarged preview, writes nothing else

Two hand-pixelled drawings, because a 16x16 icon is not a shrunk 32x32 one:

  16x16  the monitor and tower, an XP desktop on the screen: blue sky,
         a green hill and the taskbar with its green Start button.
         favicon.svg, favicon-16x16.png, and the 16 and 48 px icons in favicon.ico.
  32x32  the same desk with more of a person in it: clouds over the hill
         on the screen, a keyboard and a mug.
         favicon-32x32.png, the 32 px icon in favicon.ico, and, standing on a
         wooden desk in a dusk-blue room, apple-touch-icon.png, icon-192.png
         and icon-512.png.

Every picture is a few small sprites (one character per pixel, '.' clear)
stamped back to front. Light comes from the top left.
"""
import math
import os
import struct
import sys
import zlib

PALETTE = {
    "#": "#3b2f2a",   # outline, warm dark brown
    "W": "#fffaf0",   # ivory plastic, lit
    "w": "#f5ecd6",
    "b": "#e9ddbf",   # ivory plastic
    "m": "#d5c39f",
    "d": "#b9a37f",   # ivory plastic, in shade
    "D": "#8f7a5c",
    "k": "#5a4a3e",   # drive slots
    "G": "#6cf06a",   # power light
    "A": "#ffb43b",   # disk light
    "s": "#1e1b2e",   # the dark glass round the picture
    "1": "#1f5fd0",   # XP sky, from the top down to the horizon
    "2": "#3f86ea",
    "3": "#7fb8f6",
    "o": "#ffffff",   # clouds
    "O": "#cfe2fa",   # clouds, underside
    "g": "#79c93c",   # the green hill, lit
    "v": "#4fa62a",   # the green hill
    "V": "#337f1d",   # the green hill, in shade
    "x": "#2458d6",   # taskbar
    "j": "#3aa53a",   # Start button
    "z": "#1f93ea",   # system tray
    "R": "#d65a43",   # mug
    "Q": "#ef8467",   # mug, lit
    "q": "#a2402f",   # mug, shaded
    "c": "#4a2c1d",   # coffee
}

# ---------------------------------------------------------------- 16 x 16

MONITOR16 = [
    ".##########.",
    "#WWWWWWWWWm#",
    "#W@@@@@@@@m#",
    "#W@@@@@@@@m#",
    "#W@@@@@@@@m#",
    "#W@@@@@@@@m#",
    "#W@@@@@@@@m#",
    "#W@@@@@@@@m#",
    "#wbbbbbbbGm#",
    ".#mmmmmmmm#.",
    "..########..",
    "....#dd#....",
    "..#WWmmww#..",
    "..########..",
]

SCREEN16 = [  # goes where MONITOR16 has '@'
    "s111111s",
    "2oO22222",
    "333ggg33",
    "ggggggvv",
    "vvvvvvVV",
    "sjxxxxzs",
]

TOWER16 = [
    ".###.",
    "#WWm#",
    "#DDD#",
    "#Wbm#",
    "#DDD#",
    "#Wbm#",
    "#Wbm#",
    "#WGm#",
    "#Wbm#",
    "#Wbm#",
    "#WDm#",
    "#WDm#",
    "#mmd#",
    ".###.",
]

SMALL = [  # (sprite, x, y), back to front
    (TOWER16, 11, 0),
    (MONITOR16, 0, 2),
    (SCREEN16, 2, 4),
]

# ---------------------------------------------------------------- 32 x 32

MONITOR32 = [
    "..##################..",
    ".#WWWWWWWWWWWWWWWWww#.",
    "#Wdddddddddddddddddmm#",
    "#wmmssssssssssssssmWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wms@@@@@@@@@@@@@@sWm#",
    "#wmbssssssssssssssWWm#",
    "#wbWWWWWWWWWWWWWWWWWm#",
    "#wbbbbbbbbbbbbbbbbGbm#",
    "#wbbbbbbbbbbbbbbbbbbm#",
    ".#mmmmmmmmmmmmmmmmmm#.",
    "..##################..",
    ".......#dddddd#.......",
    "....####DDDDDD####....",
    "...#WWWWmmmmmmwwww#...",
    "...#mmmmmmmmmmmmmm#...",
    "....##############....",
]

SCREEN32 = [  # goes where MONITOR32 has '@': Windows XP's desktop
    "s111111111111s",
    "111oo111111111",
    "11ooooO1111oo1",
    "2222222222oooO",
    "33333ggggg3333",
    "3ggggggggggvv3",
    "gggggggggggvvv",
    "vggggggggvvvvV",
    "VvvvvvvvvvvVVV",
    "sjjxxxxxxxxzzs",
]

TOWER32 = [
    ".#########.",
    "#WWWWWWWWm#",
    "#Wbbbbbbbm#",
    "#Wmmmmmmmd#",
    "#WwkkkkkDm#",
    "#Wbbbbbbbm#",
    "#Wmmmmmmmd#",
    "#Wwwwwwwwm#",
    "#Wbbbbbbbm#",
    "#Wbbbbbbbm#",
    "#WbkkkkDbm#",
    "#Wbbbbbbbm#",
    "#Wbbbbbbbm#",
    "#WbbdDdbbm#",
    "#WbbDWDbbm#",
    "#WbbdDdbbm#",
    "#Wbbbbbbbm#",
    "#WbbGbAbbm#",
    "#Wbbbbbbbm#",
    "#dbDDDDDbm#",   # from here down the left edge shows under the monitor,
    "#dbbbbbbbm#",   # in its shadow
    "#dbDDDDDbm#",
    "#mmmmmmmmd#",
    ".#########.",
]

KEYBOARD32 = [
    ".##################.",
    "#WdWdWdWdWdWdWdWdWm#",
    "#dWdWWWWWWWWWWWdWdm#",
    "#mmmmmmmmmmmmmmmmmd#",
    ".##################.",
]

MUG32 = [
    ".####...",
    "#cccc#..",
    "#QRRq###",
    "#QRRq#.#",
    "#QRRq###",
    "#QRRq#..",
    ".####...",
]

LARGE = [
    (TOWER32, 20, 1),     # the tower stands a little further back
    (MONITOR32, 0, 2),
    (SCREEN32, 4, 6),
    (KEYBOARD32, 1, 27),
    (MUG32, 24, 25),
]

# ---------------------------------------------------------------- the room

# Behind the large icons: a dusk-blue wall lit a little by the screen, and a
# desk. Measured in the 32x32 drawing's pixels, so it scales with it.
WALL = "#3e5687"
GLOW = [(14, "#5b74a8"), (18, "#51699c"), (22, "#475f91")]   # radius, colour
GLOW_AT = (10.5, 11)                     # the middle of the screen
DESK_TOP, DESK_FRONT = 21, 33            # rows of the desk's back and front edges
DESK = {"top": "#a8714b", "back": "#c99264", "edge": "#5f3a26",
        "front": "#7b4c31", "shadow": "#8f5d3d"}

APP_ICONS = [  # file, size, scale of the 32x32 drawing
    ("apple-touch-icon.png", 180, 4),
    ("icon-192.png", 192, 4),
    ("icon-512.png", 512, 11),
]


def draw(layers, size):
    """Stamp the sprites back to front into a size x size grid of palette keys."""
    img = [["."] * size for _ in range(size)]
    for sprite, x0, y0 in layers:
        for j, row in enumerate(sprite):
            for i, ch in enumerate(row):
                if ch not in ".@" and 0 <= x0 + i < size and 0 <= y0 + j < size:
                    img[y0 + j][x0 + i] = ch
    return ["".join(row) for row in img]


def rgb(colour):
    return tuple(int(colour[i:i + 2], 16) for i in (1, 3, 5))


def room(art):
    """The colour of the room at a point (x, y) outside the drawing."""
    feet = {}   # the lowest pixel in each column, for the shadows on the desk
    for x in range(32):
        feet[x] = max((y for y in range(32) if art[y][x] != "."), default=None)

    def colour(x, y):
        if y >= DESK_TOP:
            if y > DESK_FRONT:
                return DESK["front"]
            if y == DESK_FRONT:
                return DESK["edge"]
            if y == DESK_TOP:
                return DESK["back"]
            if y > DESK_TOP + 1 and y - 1 in (feet.get(x), feet.get(x - 1)):
                return DESK["shadow"]
            return DESK["top"]
        d = math.hypot(x - GLOW_AT[0], y - GLOW_AT[1])
        for r, c in GLOW:   # each step dithered at its edge
            if d < r - 0.7 or (d < r + 0.7 and (x + y) % 2 == 0):
                return c
        return WALL
    return colour


def png(width, height, pixel, alpha=True):
    """A PNG from pixel(x, y) -> (r, g, b) or None for clear."""
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        for x in range(width):
            c = pixel(x, y)
            if alpha:
                raw.extend(c + (255,) if c else (0, 0, 0, 0))
            else:
                raw.extend(c)

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    head = struct.pack(">IIBBBBB", width, height, 8, 6 if alpha else 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head)
            + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def icon(art, scale):
    """The drawing on a clear background, each pixel scale x scale."""
    n = len(art) * scale

    def pixel(x, y):
        ch = art[y // scale][x // scale]
        return None if ch == "." else rgb(PALETTE[ch])
    return png(n, n, pixel)


def app_icon(art, size, scale):
    """The drawing on the desk in the room, centred, opaque."""
    off = (size - len(art) * scale) // 2
    behind = room(art)

    def pixel(x, y):
        cx, cy = (x - off) // scale, (y - off) // scale
        if 0 <= cx < len(art) and 0 <= cy < len(art) and art[cy][cx] != ".":
            return rgb(PALETTE[art[cy][cx]])
        return rgb(behind(cx, cy))
    return png(size, size, pixel, alpha=False)


def ico(images):
    """An .ico holding the given (size, png bytes) pairs."""
    head = struct.pack("<HHH", 0, 1, len(images))
    offset = len(head) + 16 * len(images)
    entries, data = b"", b""
    for size, blob in images:
        entries += struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32,
                               len(blob), offset + len(data))
        data += blob
    return head + entries + data


def svg(art):
    """One path per colour; runs of pixels merged into rectangles."""
    by_colour = {}
    for y, row in enumerate(art):
        x = 0
        while x < len(row):
            ch, w = row[x], 1
            while x + w < len(row) and row[x + w] == ch:
                w += 1
            if ch != ".":
                by_colour.setdefault(ch, []).append((x, y, w))
            x += w
    paths = []
    for ch, runs in by_colour.items():
        rects = []
        for x, y, w in runs:   # stack equal runs on consecutive rows
            for i, (rx, ry, rw, rh) in enumerate(rects):
                if rx == x and rw == w and ry + rh == y:
                    rects[i] = (rx, ry, rw, rh + 1)
                    break
            else:
                rects.append((x, y, w, 1))
        d = "".join(f"M{x} {y}h{w}v{h}h-{w}z" for x, y, w, h in rects)
        paths.append(f'<path fill="{PALETTE[ch]}" d="{d}"/>')
    n = len(art)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {n} {n}" '
            f'shape-rendering="crispEdges">{"".join(paths)}</svg>\n')


ICONS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "favicons")


def build(folder):
    small, large = draw(SMALL, 16), draw(LARGE, 32)
    files = {
        "favicon.svg": svg(small).encode(),
        "favicon-16x16.png": icon(small, 1),
        "favicon-32x32.png": icon(large, 1),
        "favicon.ico": ico([(16, icon(small, 1)), (32, icon(large, 1)), (48, icon(small, 3))]),
    }
    for name, size, scale in APP_ICONS:
        files[name] = app_icon(large, size, scale)
    for name, data in files.items():
        with open(os.path.join(folder, name), "wb") as fh:
            fh.write(data)
        print(f"wrote {name} ({len(data)} bytes)")


def preview(path):
    """Both drawings at 12x, then at 1x, 2x and 3x on a light and a dark tab colour."""
    arts = [draw(SMALL, 16), draw(LARGE, 32)]
    big, pad = 12, 24
    shelf = 3 * 32 + 16
    width = sum(len(a) * big for a in arts) + pad * (len(arts) + 1)
    height = pad + 32 * big + pad + 2 * shelf + pad
    canvas = [[(232, 228, 220)] * width for _ in range(height)]

    def put(art, x0, y0, s):
        for y, row in enumerate(art):
            for x, ch in enumerate(row):
                if ch != ".":
                    for dy in range(s):
                        canvas[y0 + y * s + dy][x0 + x * s:x0 + (x + 1) * s] = [rgb(PALETTE[ch])] * s

    x0 = pad
    for art in arts:
        put(art, x0, pad, big)
        w = len(art) * big
        for k, tab in enumerate(((241, 243, 244), (53, 54, 58))):
            y0 = pad + 32 * big + pad + k * shelf
            for y in range(y0, y0 + shelf - 8):
                canvas[y][x0:x0 + w] = [tab] * w
            sx = x0 + 8
            for s in (1, 2, 3):
                put(art, sx, y0 + 8, s)
                sx += len(art) * s + 12
        x0 += w + pad
    with open(path, "wb") as fh:
        fh.write(png(width, height, lambda x, y: canvas[y][x]))


if __name__ == "__main__":
    if sys.argv[1:2] == ["--preview"]:
        preview(sys.argv[2] if len(sys.argv) > 2 else "preview.png")
    else:
        build(sys.argv[1] if len(sys.argv) > 1 else ICONS)

"""The paths of the marbles: twelve discs rolling in a tray that has the page in it.

The page is a fixed size, and its panels lie in the tray in the same places on
every page. This lets the marbles roll into them: the walls, the name, the
picture, the tabs, the sheet and the Game of Life are all solid here, their cut
corners too, and a marble never goes where there is something to read. The
bounces are elastic, the galaxy is heavier than the others, and nothing slows
down.

Below 960px the page is one column, and the tray is the strip between the
name and the sheet. Eight marbles roll there (the "strip" paths), measured in
marbles, so that they fit a strip of any width.

A path is played backwards, forwards, backwards and so on, starting START
seconds in. That moment, which is also where a post brings them to rest, is
picked from a long run: it is the one at which they are furthest apart.

Usage: python3 _tools/roll.py assets/css/marbles.css
rewrites the "paths" section of that file. Change the numbers here together
with those in style.css, and run halt.py afterwards.
"""
import math
import random
import re
import sys

EM = 39            # px of a marble: three to each of its own 13 pixels
GALAXY = 51 / 39   # the galaxy has 17
SPEED = 2.45      # marbles a second, on average
RATE = 15         # jumps a second
START = 10         # how far into the path a page begins, in seconds
SPINS = (.8, .9, .8, .7, 1, .9, .8, 1.2, .8, .9, 1, .8)

if len(sys.argv) != 2:
    sys.exit("usage: python3 _tools/roll.py assets/css/marbles.css")
css = open(sys.argv[1], encoding="utf-8").read()
TOP, END = "/* The paths: made by _tools/roll.py. */\n", "/* The end of the paths. */\n"
if TOP not in css or END not in css:
    sys.exit("%s has no \"paths\" section to replace" % sys.argv[1])


def panel(x0, y0, x1, y1, cut=0, corner=""):
    """The outline of a panel, clockwise, with one corner cut off."""
    out = []
    for name, x, y, dx, dy in (("nw", x0, y0, 1, 1), ("ne", x1, y0, -1, 1),
                               ("se", x1, y1, -1, -1), ("sw", x0, y1, 1, -1)):
        if name != corner:
            out.append((x, y))
        elif name in ("nw", "se"):
            out += [(x, y + dy * cut), (x + dx * cut, y)]
        else:
            out += [(x + dx * cut, y), (x, y + dy * cut)]
    return out


def edges(outline):
    return list(zip(outline, outline[1:] + outline[:1]))


class Tray(object):
    """w by h, with the panels in it, for paths of that many seconds."""

    def __init__(self, w, h, panels, radii, seed, seconds):
        self.w, self.h, self.radii, self.seconds = w, h, radii, seconds
        self.lines = [e for p in panels for e in edges(p)]
        self.points = [p for outline in panels for p in outline]
        self.rng = random.Random(seed)

    def clear(self, x, y, r):
        if not (r <= x <= self.w - r and r <= y <= self.h - r):
            return False
        inside = False
        for (ax, ay), (bx, by) in self.lines:
            ex, ey = bx - ax, by - ay
            t = max(0, min(1, ((x - ax) * ex + (y - ay) * ey) / (ex * ex + ey * ey)))
            if math.hypot(x - ax - t * ex, y - ay - t * ey) < r:
                return False
            if (ay > y) != (by > y) and x < ax + (y - ay) * ex / ey:
                inside = not inside
        return not inside

    def place(self):
        pos = []
        for r in self.radii:
            while True:
                x, y = self.rng.uniform(0, self.w), self.rng.uniform(0, self.h)
                if self.clear(x, y, r * 1.02) and all(
                        math.hypot(x - a, y - b) > (r + q) * 1.05 for a, b, q in pos):
                    pos.append((x, y, r))
                    break
        return pos

    def solid(self, x, y, vx, vy, r):
        """(time, normal) of the next bounce off something that does not move."""
        best = (math.inf, 0, 0)
        if vx < 0: best = min(best, ((r - x) / vx, 1, 0))
        if vx > 0: best = min(best, ((self.w - r - x) / vx, -1, 0))
        if vy < 0: best = min(best, ((r - y) / vy, 0, 1))
        if vy > 0: best = min(best, ((self.h - r - y) / vy, 0, -1))
        for (ax, ay), (bx, by) in self.lines:
            ex, ey = bx - ax, by - ay
            length = math.hypot(ex, ey)
            nx, ny = ey / length, -ex / length     # outwards, for a clockwise outline
            toward = vx * nx + vy * ny
            if toward >= 0:
                continue
            t = (r - ((x - ax) * nx + (y - ay) * ny)) / toward
            if t < -1e-7 or t >= best[0]:
                continue
            along = ((x + vx * t - ax) * ex + (y + vy * t - ay) * ey) / (length * length)
            if 0 <= along <= 1:
                best = (max(t, 0), nx, ny)
        for px, py in self.points:
            dx, dy = x - px, y - py
            b = dx * vx + dy * vy
            if b >= 0:
                continue
            a = vx * vx + vy * vy
            d = b * b - a * (dx * dx + dy * dy - r * r)
            if d <= 0:
                continue
            t = (-b - math.sqrt(d)) / a
            if -1e-7 <= t < best[0]:
                nx, ny = dx + vx * t, dy + vy * t
                n = math.hypot(nx, ny)
                best = (max(t, 0), nx / n, ny / n)
        return best

    def run(self, until):
        """Every marble's list of (time, x, y): a point for each bounce."""
        R = self.radii
        N = len(R)
        M = [r ** 3 for r in R]
        S = [[x, y] for x, y, _ in self.place()]
        V = []
        for _ in R:
            a = self.rng.uniform(0, 2 * math.pi)
            V.append([math.cos(a) * SPEED * 1.12, math.sin(a) * SPEED * 1.12])
        paths = [[(0.0, x, y)] for x, y in S]
        now = 0.0

        def pair(i, j):
            dx, dy = S[i][0] - S[j][0], S[i][1] - S[j][1]
            vx, vy = V[i][0] - V[j][0], V[i][1] - V[j][1]
            b = dx * vx + dy * vy
            if b >= 0:
                return math.inf
            a, s = vx * vx + vy * vy, R[i] + R[j]
            d = b * b - a * (dx * dx + dy * dy - s * s)
            return max((-b - math.sqrt(d)) / a, 0) if d > 0 else math.inf

        # the moment (since 0) of every marble's next bounce, worked out again
        # only for the ones that have just had one
        wall = [None] * N
        meet = [[math.inf] * N for _ in R]

        def plan(i):
            t, nx, ny = self.solid(S[i][0], S[i][1], V[i][0], V[i][1], R[i])
            wall[i] = (now + t, nx, ny)
            for j in range(N):
                if j != i:
                    meet[i][j] = meet[j][i] = now + pair(i, j)

        for i in range(N):
            plan(i)
        while now < until:
            w = min(range(N), key=lambda i: wall[i][0])
            t, i, j = min((meet[i][j], i, j) for i in range(N) for j in range(i))
            hit = wall[w][0] <= t
            t = wall[w][0] if hit else t
            for k in range(N):
                S[k][0] += V[k][0] * (t - now)
                S[k][1] += V[k][1] * (t - now)
            now = t
            if hit:
                _, nx, ny = wall[w]
                d = 2 * (V[w][0] * nx + V[w][1] * ny)
                V[w][0] -= d * nx
                V[w][1] -= d * ny
                moved = (w,)
            else:
                nx, ny = S[i][0] - S[j][0], S[i][1] - S[j][1]
                n = math.hypot(nx, ny)
                nx, ny = nx / n, ny / n
                p = 2 * ((V[i][0] - V[j][0]) * nx + (V[i][1] - V[j][1]) * ny) / (M[i] + M[j])
                V[i][0] -= p * M[j] * nx
                V[i][1] -= p * M[j] * ny
                V[j][0] += p * M[i] * nx
                V[j][1] += p * M[i] * ny
                moved = (i, j)
            for k in moved:
                paths[k].append((now, S[k][0], S[k][1]))
            for k in moved:
                plan(k)
        return paths

    def pick(self, paths, until):
        """The most room there ever is between two of them, and when: START before
        the end of what is kept."""
        best = (0, self.seconds)
        t = self.seconds
        while t < until - START - 1:
            room, spots = math.inf, []
            for p, r in zip(paths, self.radii):
                x, y = where(p, t)
                room = min([room] + [math.hypot(x - a, y - b) - r - q for a, b, q in spots])
                if room <= best[0]:
                    break
                spots.append((x, y, r))
            else:
                best = (room, t)
            t += 0.25
        return best

    def cut(self):
        until = LONG
        paths = self.run(until)
        room, t = self.pick(paths, until)
        a, b = t + START - self.seconds, t + START
        out = []
        for p, r in zip(paths, self.radii):
            keep = [(a,) + where(p, a)] + [q for q in p if a < q[0] < b] + [(b,) + where(p, b)]
            size = 2 * r
            out.append([((u - a) / self.seconds, (x - r) / size, (y - r) / size) for u, x, y in keep])
        print("%d marbles, %d s: at the start %.2f marbles apart; %d points" % (
            len(paths), self.seconds, room, sum(map(len, out))))
        return out


def where(path, t):
    lo, hi = 0, len(path) - 1
    while hi - lo > 1:
        mid = (lo + hi) // 2
        lo, hi = (mid, hi) if path[mid][0] <= t else (lo, mid)
    (t0, x0, y0), (t1, x1, y1) = path[lo], path[hi]
    q = (t - t0) / (t1 - t0)
    return x0 + (x1 - x0) * q, y0 + (y1 - y0) * q


LONG = 20000     # how many seconds to pick from


def px(*values):
    return [v / EM for v in values]


# The tray of 1065 by 550px, as style.css lays it out
wide = Tray(
    *px(1065, 550),
    [panel(*px(-9, -9, 390, 90, 15), "se"),            # the name
     panel(*px(935, -9, 1074, 120, 15), "sw"),         # the picture
     panel(*px(-9, 275, 159, 309, 15), "ne"),          # the tabs
     panel(*px(-9, 300, 660, 559, 15), "ne"),          # the sheet
     panel(*px(675, 340, 1074, 559, 15), "nw")],       # the Game of Life
    [.5] * 7 + [GALAXY / 2] + [.5] * 4, 4, 90)

# The strip below 960px: 13 marbles wide and 6.5 high
strip = Tray(13, 6.5, [], [.5] * 7 + [GALAXY / 2], 4, 45)


def number(v):
    s = ("%.2f" % v).rstrip("0").rstrip(".")
    s = re.sub(r"^(-?)0\.", r"\1.", s)
    return "0" if s in ("", "-", "-0") else s


def keyframes(name, path, seconds):
    lines = ["@keyframes %s {" % name]
    for k, (u, x, y) in enumerate(path):
        steps = ""
        if k + 1 < len(path):
            steps = ";animation-timing-function:steps(%d)" % max(1, round((path[k + 1][0] - u) * seconds * RATE))
        offset = ("%.3f" % (u * 100)).rstrip("0").rstrip(".")
        lines.append("  %s%%{translate:%sem %sem%s}" % (offset, number(x), number(y), steps))
    return "\n".join(lines + ["}"])


def rules(name, tray, paths, pad=""):
    return "\n\n".join(
        "%s.marbles i:nth-child(%d) {\n%s  animation: %s-%d %ds -%ds infinite alternate-reverse,\n"
        "%s             marble-spin %ss steps(8) infinite;\n%s}" % (
            pad, k, pad, name, k, tray.seconds, START, pad, ("%g" % SPINS[k - 1]).lstrip("0"), pad)
        for k, _ in enumerate(paths, 1))


a, b = wide.cut(), strip.cut()
section = "\n\n".join(
    ["", rules("marble", wide, a), "@media (max-width: 959px) {\n%s\n}" % rules("strip", strip, b, "  ")]
    + [keyframes("marble-%d" % k, p, wide.seconds) for k, p in enumerate(a, 1)]
    + [keyframes("strip-%d" % k, p, strip.seconds) for k, p in enumerate(b, 1)]).lstrip("\n")
css = css[:css.index(TOP) + len(TOP)] + "\n" + section + "\n\n" + css[css.index(END):]
with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as out:
    out.write(css)

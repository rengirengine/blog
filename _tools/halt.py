"""The keyframes that bring the marbles and the Game of Life to a stop on a post.

The page's animations are stepped (the marbles jump about 15 times a
second, the Game of Life ticks 5 times a second). To stop them the way a
GIF slows down, time itself is slowed: real time t is mapped to
s(t) = t - t^2 / (2T), whose speed falls from 1 to 0 over T seconds, so
the steps arrive further and further apart and then stop. The paths are
the marbles' own paths, bounces included, read from marbles.css.

The stop covers the stretch just before the moment every other page starts
its animations at. A post leaves everything one frame short of where the
next page begins, so leaving a post carries on forward instead of jumping
back. The marbles come to rest on whole pixels, where their own are sharp.
Timings are read from the running animations in marbles.css, so run this again
after changing them, or after roll.py.

Below 960px the Game of Life comes after the post, not beside it, and goes on.

Usage: python3 _tools/halt.py assets/css/marbles.css
rewrites the "slow stop" section at the end of that file.
"""
import math
import re
import sys

T = 2.5          # seconds from full speed to standstill
LIFE = ".life i"  # the Game of Life's rule
CELL = 10        # px of one of its cells
GAP = 0.001      # the stop ends this long before the other pages start

if len(sys.argv) != 2:
    sys.exit("usage: python3 _tools/halt.py assets/css/marbles.css")
MARK = "which replaces everything below. */\n"
css = open(sys.argv[1], encoding="utf-8").read()
if MARK not in css:
    sys.exit("%s has no \"slow stop\" section to replace" % sys.argv[1])
css = css[:css.index(MARK) + len(MARK)]


def rule(selector, pad=""):
    """The body of the rule for selector; pad is its indentation in a media query."""
    m = re.search(r"^%s%s \{([^}]*)\}" % (pad, re.escape(selector)), css, re.M)
    return m and m.group(1)


def timing(name, body):
    """Duration and start time of the animation called name in a rule body.

    The start is how far into the animation a page begins: minus the delay."""
    entry = re.search(r"(?<![\w-])%s ([^,;]*)" % re.escape(name), body).group(1)
    times = [float(v) for v in re.findall(r"(-?[\d.]+)s\b", entry)]
    return times[0], -(times[1] if len(times) > 1 else 0.0)


def keyframes(name):
    body = re.search(r"@keyframes %s \{(.*?)\n\}" % re.escape(name), css, re.S).group(1)
    out = []
    for m in re.finditer(
        r"([\d.]+)%\{translate:([-\d.]+)em ([-\d.]+)em"
        r"(?:;animation-timing-function:steps\((\d+)\))?\}", body):
        out.append((float(m.group(1)) / 100, float(m.group(2)), float(m.group(3)),
                    int(m.group(4)) if m.group(4) else None))
    return out


def at(kfs, p):
    """Position on a path at progress p, with each interval's steps()."""
    for j in range(len(kfs) - 1):
        o0, x0, y0, n = kfs[j]
        o1, x1, y1, _ = kfs[j + 1]
        if o0 <= p < o1:
            q = (p - o0) / (o1 - o0)
            e = math.floor(n * q + 1e-9) / n
            return (round(x0 + (x1 - x0) * e, 2), round(y0 + (y1 - y0) * e, 2))
    return (kfs[-1][1], kfs[-1][2])


def step(v, duration, n):
    """Which of n steps a looping animation shows at time v."""
    return math.floor(n * ((v / duration) % 1) + 1e-9) % n


def before(start):
    """Animation time at halt time s, for an animation that pages start at start."""
    return lambda s: start - GAP - T / 2 + s


def path_state(kfs, duration, start):
    clock = before(start)

    def state(s):
        a = clock(s)
        i = math.floor(a / duration)
        f = (a - i * duration) / duration
        return at(kfs, 1 - f if i % 2 == 0 else f)   # alternate-reverse: even runs go back
    return state


def spin_state(period, start):
    clock = before(start)
    return lambda s: step(clock(s), period, 8)


def life_state(life, fly):
    (life_dur, life_start), (fly_dur, fly_start) = life, fly
    life_clock, fly_clock = before(life_start), before(fly_start)

    def state(s):
        ships = step(fly_clock(s), fly_dur, 70)
        ships = ships if ships <= 35 else ships - 70   # the tile repeats every 140 cells
        return (2 * CELL * ships, -36 * CELL * step(life_clock(s), life_dur, 4))
    return state


def real_time(s):
    return T - math.sqrt(max(T * T - 2 * T * s, 0))


def changes(state):
    """(real time, state) for the start and every change until standstill."""
    end = T / 2
    out = [(0.0, state(0.0))]
    ds = 0.0005
    s = 0.0
    while s < end:
        s2 = min(s + ds, end)
        if state(s2) != out[-1][1]:
            lo, hi = s, s2        # find the exact moment of the change
            for _ in range(40):
                mid = (lo + hi) / 2
                if state(mid) != out[-1][1]:
                    hi = mid
                else:
                    lo = mid
            t = real_time(hi)
            if t - out[-1][0] < 0.001 or t < 0.017:
                out[-1] = (out[-1][0], state(hi))   # same moment, or before the first paint
            else:
                out.append((t, state(hi)))
        s = s2
    return out


def pct(t):
    v = f"{t / T * 100:.3f}".rstrip("0").rstrip(".")
    return v[1:] if v.startswith("0.") else v


def emit(name, frames, fmt, rest=None):
    """The keyframes; rest writes the state they end in, if fmt should not."""
    *moving, (stop, last) = frames
    lines = [f"@keyframes {name} {{"]
    for t, st in moving:
        lines.append(f"  {pct(t)}%{{{fmt(st)}}}")
    for t in dict.fromkeys((pct(stop), "100")):
        lines.append(f"  {t}%{{{(rest or fmt)(last)}}}")
    lines.append("}")
    return "\n".join(lines)


def em(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    s = s.replace("-0.", "-.") if s.startswith("-0.") else s
    s = s[1:] if s.startswith("0.") else s
    return (s if s not in ("", "-") else "0") + "em"


def px(v):
    return f"{v}px" if v else "0"


# the tray's marbles, and those of the strip that it is below 960px
marbles = []
for path, pad in (("marble", ""), ("strip", "  ")):
    n = 1
    while rule(f".marbles i:nth-child({n})", pad):
        body = rule(f".marbles i:nth-child({n})", pad)
        marbles.append((path, n, timing(f"{path}-{n}", body), timing("marble-spin", body)))
        n += 1

blocks = []
for path, n, (duration, start), _ in marbles:
    frames = changes(path_state(keyframes(f"{path}-{n}"), duration, start))
    blocks.append(emit(f"{path}-{n}-halt", frames,
                       lambda st: f"translate:{em(st[0])} {em(st[1])}",
                       lambda st: f"translate:{em(st[0])} {em(st[1])};"
                                  f"translate:round({em(st[0])},1px) round({em(st[1])},1px)"))

spins = sorted({spin for _, _, _, spin in marbles})
names = {}
for period, start in spins:
    names[(period, start)] = f"spin-halt-{round(period * 10)}" + (f"-{round(start * 100)}" if start else "")
    frames = changes(spin_state(period, start))
    blocks.append(emit(names[(period, start)], frames,
                       lambda st: f"background-position-x:calc({-st} * var(--px))" if st else "background-position-x:0"))

life_rule = rule(LIFE)
frames = changes(life_state(timing("life", life_rule), timing("fly", life_rule)))
blocks.append(emit("life-halt", frames,
                   lambda st: f"background-position:{px(st[0])} {px(st[1])},0 {px(st[1])}"))



def rules(path):
    return "\n\n".join(
        f"  :root:has(.post-head) .marbles i:nth-child({n}) {{\n"
        f"    animation: {path}-{n}-halt {T:g}s step-end forwards,\n"
        f"               {names[spin]} {T:g}s step-end forwards, var(--arrive);\n  }}"
        for p, n, _, spin in marbles if p == path)


MOTION = "(prefers-reduced-motion: no-preference)"
with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as out:
    print(css, file=out)
    print("\n\n".join(blocks), file=out)
    print(f"""
@media {MOTION} and (min-width: 960px) {{
  :root:has(.post-head) {LIFE} {{
    animation: life-halt {T:g}s step-end forwards, var(--arrive);
  }}
}}

@media {MOTION} {{
{rules("marble")}
}}

@media {MOTION} and (max-width: 959px) {{
{rules("strip")}
}}""", file=out)

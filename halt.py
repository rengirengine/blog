"""Generates the CSS that stops the blog's background animations on post pages.

The marbles and the Game of Life behind the page move in discrete steps.
On a post the interval between two steps grows until nothing moves any
more: screen time t is mapped to animation time s(t) = t - t^2 / (2T),
whose speed falls from 1 to 0 over T seconds. The marble paths, bounces
included, are read from style.css.

The stop ends just before the state in which every other page starts the
animations, so leaving a post continues the motion forward.

    python3 halt.py style.css > halt.css

The output replaces the generated keyframes in the "slow stop" section of
style.css, and it has to be generated again whenever a marble path or
timing changes.
halt.exs is a port of this script that formats every number the same way.
"""
import math
import re
import sys

T = 2.5          # duration of the stop on screen, in seconds
LIFE = ":is(.sidebar h2, .title p, .switch .caption)::before"  # elements with the Game of Life
GAP = 0.001      # the stop ends this much animation time before other pages begin

css = open(sys.argv[1]).read()


def rule(selector):
    """Body of the top-level rule for selector; indented rules inside @media do not match."""
    return re.search(r"^%s \{([^}]*)\}" % re.escape(selector), css, re.M).group(1)


def timing(name, body):
    """(duration, start) of the named animation in a rule body.

    The start is how far into its loop a page begins the animation, which is
    the negated delay: a delay of -2s gives 2.0."""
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
    """Position at progress p (0 to 1) along a path, in steps(n) jumps between keyframes."""
    for j in range(len(kfs) - 1):
        o0, x0, y0, n = kfs[j]
        o1, x1, y1, _ = kfs[j + 1]
        if o0 <= p < o1:
            q = (p - o0) / (o1 - o0)
            e = math.floor(n * q + 1e-9) / n
            return (round(x0 + (x1 - x0) * e, 2), round(y0 + (y1 - y0) * e, 2))
    return (kfs[-1][1], kfs[-1][2])


def step(v, duration, n):
    """Frame index (0 to n - 1) of a looping steps(n) animation at time v."""
    return math.floor(n * ((v / duration) % 1) + 1e-9) % n


def before(start):
    """Animation time at moment s of the stop, for an animation that pages begin at start."""
    return lambda s: start - GAP - T / 2 + s


def path_state(kfs, duration, start):
    clock = before(start)

    def state(s):
        a = clock(s)
        i = math.floor(a / duration)
        f = (a - i * duration) / duration
        return at(kfs, 1 - f if i % 2 == 0 else f)   # alternate-reverse: even-numbered passes run backwards
    return state


def spin_state(period, start):
    clock = before(start)
    return lambda s: step(clock(s), period, 8)


def life_state(life, fly):
    (life_dur, life_start), (fly_dur, fly_start) = life, fly
    life_clock, fly_clock = before(life_start), before(fly_start)

    def state(s):
        ships = step(fly_clock(s), fly_dur, 70)
        ships = ships if ships <= 35 else ships - 70   # the background tile repeats every 700px, i.e. 70 steps
        return (10 * ships, -180 * step(life_clock(s), life_dur, 4))
    return state


def real_time(s):
    return T - math.sqrt(max(T * T - 2 * T * s, 0))


def changes(state):
    """(screen time, state) for the start and for every change until the motion stops."""
    end = T / 2
    out = [(0.0, state(0.0))]
    ds = 0.0005
    s = 0.0
    while s < end:
        s2 = min(s + ds, end)
        if state(s2) != out[-1][1]:
            lo, hi = s, s2        # bisection for the exact moment of the change
            for _ in range(40):
                mid = (lo + hi) / 2
                if state(mid) != out[-1][1]:
                    hi = mid
                else:
                    lo = mid
            t = real_time(hi)
            if t - out[-1][0] < 0.001 or t < 0.017:
                out[-1] = (out[-1][0], state(hi))   # too close to the previous change, or before the first frame
            else:
                out.append((t, state(hi)))
        s = s2
    return out


def pct(t):
    v = f"{t / T * 100:.3f}".rstrip("0").rstrip(".")
    return v[1:] if v.startswith("0.") else v


def emit(name, frames, fmt):
    lines = [f"@keyframes {name} {{"]
    for t, st in frames:
        lines.append(f"  {pct(t)}%{{{fmt(st)}}}")
    if pct(frames[-1][0]) != "100":
        lines.append(f"  100%{{{fmt(frames[-1][1])}}}")
    lines.append("}")
    return "\n".join(lines)


def em(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    s = s.replace("-0.", "-.") if s.startswith("-0.") else s
    s = s[1:] if s.startswith("0.") else s
    return (s if s not in ("", "-") else "0") + "em"


def px(v):
    return f"{v}px" if v else "0"


marbles = []
n = 1
while re.search(r"^\.marbles i:nth-child\(%d\) \{" % n, css, re.M):
    body = rule(r".marbles i:nth-child(%d)" % n)
    marbles.append((n, timing(f"marble-{n}", body), timing("marble-spin", body)))
    n += 1

blocks = []
for n, (duration, start), _ in marbles:
    frames = changes(path_state(keyframes(f"marble-{n}"), duration, start))
    blocks.append(emit(f"marble-{n}-halt", frames,
                       lambda st: f"translate:{em(st[0])} {em(st[1])}"))

spins = sorted({spin for _, _, spin in marbles})
names = {}
for period, start in spins:
    names[(period, start)] = f"spin-halt-{round(period * 10)}" + (f"-{round(start * 100)}" if start else "")
    frames = changes(spin_state(period, start))
    blocks.append(emit(names[(period, start)], frames,
                       lambda st: f"background-position-x:{-st}em" if st else "background-position-x:0"))

life_rule = rule(LIFE)
frames = changes(life_state(timing("life", life_rule), timing("fly", life_rule)))
blocks.append(emit("life-halt", frames,
                   lambda st: f"background-position:{px(st[0])} {px(st[1])},0 {px(st[1])}"))

rules = []
for n, _, spin in marbles:
    rules.append(f"  :root:has(.post-head) .marbles i:nth-child({n}) {{\n"
                 f"    animation: marble-{n}-halt {T:g}s step-end forwards,\n"
                 f"               {names[spin]} {T:g}s step-end forwards;\n  }}")

print("\n\n".join(blocks))
print()
print("@media (prefers-reduced-motion: no-preference) {")
print(f"  :root:has(.post-head) {LIFE} {{\n"
      f"    animation: life-halt {T:g}s step-end forwards;\n  }}\n")
print("\n\n".join(rules))
print("}")

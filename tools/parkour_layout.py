"""Lays out the parkour course and checks it, for ParkourService's LAYOUT.

Run `python3 tools/parkour_layout.py` to check the layout (every jump
possible, no piece skippable, nothing overhead), or add `--lua` to print the
LAYOUT table to paste into src/server/Systems/ParkourService.luau. The smoke
test checks the same things on the real course.
"""
import math, sys, json

G, JH, RUN = 196.2, 7.2, 16
V0 = math.sqrt(2 * G * JH)
def reach(rise):
    if rise >= JH: return 0
    return RUN * (V0 + math.sqrt(V0 * V0 - 2 * G * rise)) / G

S0 = 40.0          # straight run out from the door before the spiral
R = 22.0           # spiral radius
CX, CZ = -R, S0    # tree centre (relative to the doorway)

def path(s):
    """Position and heading (unit tangent) at arc length s."""
    if s <= S0:
        return (0.0, s), (0.0, 1.0)
    phi = (s - S0) / R
    return (CX + R * math.cos(phi), CZ + R * math.sin(phi)), (-math.sin(phi), math.cos(phi))

# kind, along, across, gap before (to the safe part), rise, guard (lava at the near end)
PLAN = [
    ("Present", 4.4, 4.4, 2.8, 1.4, 0),
    ("Disc", 4.2, 4.2, 3.6, 2.0, 0),
    ("Pad", 7.0, 4.2, 3.6, 1.2, 2.2),
    ("Present", 4.2, 4.2, 3.6, 2.0, 0),
    ("Ice", 4.0, 4.0, 3.6, 2.0, 0),
    ("Bridge", 12.0, 4.0, 4.0, 0.0, 0.8),
    ("Disc", 4.2, 4.2, 3.6, 2.0, 0),
    ("Present", 4.0, 4.0, 3.6, 2.0, 0),
    ("Beam", 8.0, 2.6, 3.6, 0.4, 0),
    ("Ice", 4.0, 4.0, 3.6, 2.0, 0),
    ("Pad", 7.0, 4.2, 3.6, 1.2, 2.2),
    ("Disc", 4.2, 4.2, 3.6, 2.0, 0),
    ("Present", 4.0, 4.0, 3.6, 2.0, 0),
    ("Bridge", 12.0, 4.0, 4.0, 0.0, 0.8),
    ("Ice", 4.0, 4.0, 3.6, 2.0, 0),
    ("Beam", 8.0, 2.6, 3.6, 0.4, 0),
    ("Disc", 4.2, 4.2, 3.6, 2.0, 0),
    ("Pad", 7.0, 4.2, 3.6, 1.2, 2.2),
    ("Present", 4.0, 4.0, 3.8, 2.0, 0),
    ("Bridge", 12.0, 4.0, 4.0, 0.0, 0.8),
    ("Ice", 4.0, 4.0, 3.6, 2.0, 0),
]

FINAL = ("Present", 4.0, 4.0, 2.0)   # the last step, turned in toward the top
TOP_RADIUS = 8.5
# A character reaches a stud or two past the jump itself (its feet hang
# over the edges): skipping a piece must still fall this far short.
SKIP_MARGIN = 2.0

steps = [dict(kind="Landing", x=0.0, z=2.5, h=0.0, along=5.0, across=10.0, yaw=0.0, guard=0.0, s=2.5)]
s_end = 5.0  # arc length at the far edge of the previous step
h = 0.0
for kind, along, across, gap, rise, guard in PLAN:
    # The gap is to the safe part; the lava guard sits inside it.
    s_mid = s_end + (gap - guard) + along / 2
    (x, z), (tx, tz) = path(s_mid)
    h += rise
    steps.append(dict(kind=kind, x=x, z=z, h=h, along=along, across=across, yaw=math.atan2(tx, tz), guard=guard, s=s_mid))
    s_end = s_mid + along / 2

# The final step: in from the spiral toward the middle, then the top.
last = steps[-1]
phi_last = math.atan2(last["z"] - CZ, last["x"] - CX)
phi_final = phi_last + 0.34
r_final = TOP_RADIUS + 4.0 + FINAL[1] / 2
fx, fz = CX + r_final * math.cos(phi_final), CZ + r_final * math.sin(phi_final)
ux, uz = -(fx - CX) / r_final, -(fz - CZ) / r_final
h += FINAL[3]
steps.append(dict(kind=FINAL[0], x=fx, z=fz, h=h, along=FINAL[1], across=FINAL[2], yaw=math.atan2(ux, uz), guard=0.0, s=0))
h += 2.0
steps.append(dict(kind="Top", x=CX, z=CZ, h=h, along=TOP_RADIUS * 2, across=TOP_RADIUS * 2, yaw=0.0, guard=0.0, s=0))

ROUND = {"Disc", "Top"}

def corners(st, safe=False):
    yaw = st["yaw"]; cx, cz = st["x"], st["z"]
    along = st["along"]; off = 0.0
    if safe and st["guard"] > 0:
        along -= st["guard"]; off = st["guard"] / 2
    ax, az = math.sin(yaw), math.cos(yaw)       # local +Z (along)
    bx, bz = math.cos(yaw), -math.sin(yaw)      # local +X (across)
    cx += ax * off; cz += az * off
    out = []
    for a, b in ((1, 1), (1, -1), (-1, -1), (-1, 1)):
        out.append((cx + ax * a * along / 2 + bx * b * st["across"] / 2, cz + az * a * along / 2 + bz * b * st["across"] / 2))
    return out

def seg_point(p, a, b):
    abx, abz = b[0] - a[0], b[1] - a[1]
    t = max(0, min(1, ((p[0] - a[0]) * abx + (p[1] - a[1]) * abz) / (abx * abx + abz * abz)))
    return math.hypot(p[0] - a[0] - abx * t, p[1] - a[1] - abz * t)

def inside(p, poly):
    sign = 0
    for i in range(4):
        a, b = poly[i], poly[(i + 1) % 4]
        cross = (b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0])
        if cross != 0:
            if sign == 0: sign = 1 if cross > 0 else -1
            elif (cross > 0) != (sign > 0): return False
    return True

def poly_dist(P, Q):
    if any(inside(p, Q) for p in P) or any(inside(q, P) for q in Q): return 0.0
    d = min(seg_point(p, Q[i], Q[(i + 1) % 4]) for p in P for i in range(4))
    return min(d, min(seg_point(q, P[i], P[(i + 1) % 4]) for q in Q for i in range(4)))

def gap(a, b, safe=True):
    ra, rb = a["kind"] in ROUND, b["kind"] in ROUND
    if ra and rb:
        return max(0, math.hypot(a["x"] - b["x"], a["z"] - b["z"]) - a["along"] / 2 - b["along"] / 2)
    if ra or rb:
        c, r = (a, b) if ra else (b, a)
        poly = corners(r, safe)
        p = (c["x"], c["z"])
        d = 0 if inside(p, poly) else min(seg_point(p, poly[i], poly[(i + 1) % 4]) for i in range(4))
        return max(0, d - c["along"] / 2)
    return poly_dist(corners(a, safe), corners(b, safe))

ok = True
real = 0
for i in range(1, len(steps)):
    a, b = steps[i - 1], steps[i]
    rise = b["h"] - a["h"]
    g = gap(a, b)
    lim = reach(rise) - 1.5
    bad = rise >= JH - 2 or g > lim
    if g >= 3: real += 1
    if bad: ok = False
    print(f"{i:2d} {b['kind']:8s} h {b['h']:5.1f} rise {rise:3.1f} gap {g:4.2f} (max {lim:4.2f}){'  <-- BAD' if bad else ''}")

# No skipping: no later step but the next is reachable, with room to spare.
worst = 99
for i, a in enumerate(steps):
    for j in range(i + 2, len(steps)):
        b = steps[j]
        rise = b["h"] - a["h"]
        if rise >= JH - 0.2: continue
        g = gap(a, b, safe=True)
        need = reach(max(rise, 0)) + SKIP_MARGIN
        worst = min(worst, g - need)
        if g < need:
            print(f"SKIP {i}->{j}: gap {g:.2f} < {need:.2f} (rise {rise:.1f})"); ok = False
# Headroom: footprints within 1.5 studs differ by 14 or more, unless consecutive.
for i, a in enumerate(steps):
    for j in range(i + 2, len(steps)):
        b = steps[j]
        if gap(a, b, safe=False) < 1.5 and abs(a["h"] - b["h"]) < 14:
            print(f"STACK {i}/{j}: dh {abs(a['h'] - b['h']):.1f}"); ok = False

xs = [c[0] for st in steps for c in corners(st)]
zs = [c[1] for st in steps for c in corners(st)]
print(f"steps {len(steps)} real {real} top {h:.1f} skip-margin {worst:.2f} x {min(xs):.1f}..{max(xs):.1f} z {min(zs):.1f}..{max(zs):.1f} arc {(s_end - S0) / (2 * math.pi * R):.2f} laps")
print("OK" if ok else "PROBLEMS")
if "--lua" in sys.argv:
    def f(v): return f"{v:.3f}".rstrip("0").rstrip(".") if abs(v) > 1e-9 else "0"
    for st in steps:
        print(f'\t{{ kind = "{st["kind"]}", x = {f(st["x"])}, height = {f(st["h"])}, z = {f(st["z"])}, width = {f(st["across"])}, depth = {f(st["along"])}, yaw = {f(st["yaw"])}, guard = {f(st["guard"])} }},')

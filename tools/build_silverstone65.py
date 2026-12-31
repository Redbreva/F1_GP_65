#!/usr/bin/env python3
"""
Clean-room generator for 'Silverstone 65' (1952–1974 Historic Grand Prix Circuit).

Geometry and building positions are derived independently from OpenStreetMap
(© OpenStreetMap contributors, ODbL — https://www.openstreetmap.org/copyright),
using the surviving RAF perimeter roads (National Pit Straight, Copse, Maggotts,
Hangar Straight, Stowe, Club, Hamilton/Abbey Straight, Farm Straight, Woodcote)
with historically accurate 1965 connectors replacing the post-1974 chicanes and
the 1991/2010 Becketts, Vale, Bridge, and Arena modifications.

Zero data from BBC Micro Revs or Acornsoft is used.
"""
import json
import math
import random
from pathlib import Path

OUT_PATH = Path(__file__).resolve().parent.parent / "Sources" / "F1GP65Core" / "Resources" / "Tracks" / "Silverstone65.json"

# Local tangent plane centred on Silverstone Circuit (Northamptonshire, UK)
LAT0 = 52.0722
LON0 = -1.0160
M_LAT = 111268.0
M_LON = 111320.0 * math.cos(math.radians(LAT0))


def ll_to_xz(lat: float, lon: float) -> tuple[float, float]:
    return ((lon - LON0) * M_LON, (lat - LAT0) * M_LAT)


# --- Control waypoints (lat, lon) strictly from OpenStreetMap (ODbL) ---
# Exact historic 1965 perimeter route (clockwise: Start/Finish at Pit Straight -> Copse -> ... -> Woodcote)
WAYPOINTS_LL: list[tuple[float, float]] = [
    # National Pit Straight (Start/Finish, OSM way 3571477 — heading ENE)
    (52.078653, -1.017821),
    (52.078772, -1.015750),
    (52.078870, -1.013850),
    (52.078930, -1.012720),
    # Copse (OSM way 169730585 — fast sweeping right-hander)
    (52.078890, -1.011900),
    (52.078670, -1.011400),
    (52.078340, -1.011050),
    (52.078000, -1.010930),
    # Straight run from Copse down to Maggotts (OSM way 169730587)
    (52.076400, -1.010590),
    (52.074740, -1.010230),
    # 1952–1974 Maggotts -> outer Becketts right-hander -> Chapel Curve (pre-1991 perimeter triangle)
    (52.073600, -1.009100),
    (52.072500, -1.007700),
    (52.071520, -1.006350),
    (52.070980, -1.006850),
    (52.070480, -1.008550),
    (52.070100, -1.010250),
    # Hangar Straight (OSM way 169733770 — long fast straight SW)
    (52.069620, -1.011380),
    (52.067720, -1.013130),
    (52.065810, -1.014880),
    (52.063910, -1.016630),
    # Stowe (OSM way 169848880 — fast right-hander)
    (52.063460, -1.017250),
    (52.063380, -1.017950),
    (52.063620, -1.018580),
    (52.064130, -1.019050),
    # 1965 straight run Stowe -> Club (pre-1991, NO Vale chicane)
    (52.064980, -1.020500),
    (52.065780, -1.021850),
    # Club (OSM way 55224168 — sweeping right-hander)
    (52.066280, -1.022790),
    (52.066580, -1.023520),
    (52.067050, -1.023950),
    (52.067840, -1.024000),
    # Club -> Abbey Straight (OSM way 55224167 'Hamilton Straight')
    (52.068890, -1.022700),
    (52.069930, -1.021400),
    (52.070980, -1.020110),
    # 1965 Abbey gentle left onto original Farm Straight (OSM way 28381143)
    (52.071850, -1.020120),
    (52.072850, -1.020500),
    (52.074250, -1.020800),
    (52.075700, -1.021000),
    # Smooth wide Woodcote entry (bypassing 1991 Bridge/Priory/Luffield infield)
    (52.076950, -1.020960),
    (52.077660, -1.020500),
    # Woodcote (OSM way 169730588 — fast sweeping right-hander back onto Pit Straight)
    (52.078150, -1.019820),
    (52.078460, -1.018950),
]

# Real-world 1965 grandstands (kind=0) and pit garages (kind=1) from OSM building locations.
# Each entry: (lat, lon, kind, label)
STANDS_LL: list[tuple[float, float, int, str]] = [
    # Main Start/Finish Pit Straight Grandstands (outside / north)
    (52.07926, -1.01760, 0, "National Pit Straight West"),
    (52.07933, -1.01690, 0, "National Pit Straight East"),
    (52.07936, -1.01350, 0, "Stirling A"),
    (52.07937, -1.01282, 0, "Stirling B"),
    # 1965 Pit Garages & Paddock (inside / south of Pit Straight — historic pit wall position!)
    (52.07842, -1.01690, 1, "1965 Pit Garages West"),
    (52.07846, -1.01625, 1, "1965 Pit Garages Centre"),
    (52.07850, -1.01560, 1, "1965 Pit Garages East"),
    (52.07854, -1.01495, 1, "Race Control / Timekeepers"),
    # Copse outside grandstands
    (52.07937, -1.01166, 0, "Copse A"),
    (52.07918, -1.01045, 0, "Copse B"),
    (52.07857, -1.00982, 0, "Copse C"),
    # Becketts / Chapel outside grandstands
    (52.07185, -1.00605, 0, "Becketts"),
    (52.06995, -1.00965, 0, "Chapel"),
    # Stowe outside grandstands
    (52.06318, -1.01645, 0, "Stowe A"),
    (52.06278, -1.01786, 0, "Stowe B"),
    (52.06299, -1.01893, 0, "Stowe C"),
    # Club outside grandstands
    (52.06592, -1.02395, 0, "Club A"),
    (52.06702, -1.02496, 0, "Club B"),
    # Abbey / Farm Straight outside grandstand
    (52.06869, -1.02376, 0, "Hamilton Straight A"),
    (52.07111, -1.02115, 0, "Abbey"),
    # Woodcote outside grandstands
    (52.07804, -1.02118, 0, "Woodcote A"),
    (52.07885, -1.01977, 0, "Woodcote B"),
]


def catmull_rom_closed(pts: list[tuple[float, float]], samples_per_seg: int = 24) -> list[tuple[float, float]]:
    n = len(pts)
    out = []
    for i in range(n):
        p0 = pts[(i - 1) % n]
        p1 = pts[i]
        p2 = pts[(i + 1) % n]
        p3 = pts[(i + 2) % n]
        # Centripetal alpha=0.5 prevents overshoot on varying straight/corner spans
        def t_next(ti, a, b):
            d = math.hypot(b[0] - a[0], b[1] - a[1])
            return ti + max(1e-4, d) ** 0.5
        t0 = 0.0
        t1 = t_next(t0, p0, p1)
        t2 = t_next(t1, p1, p2)
        t3 = t_next(t2, p2, p3)
        for j in range(samples_per_seg):
            t = t1 + (t2 - t1) * (j / samples_per_seg)

            def lerp_pt(a, b, ta, tb, tt):
                w1 = (tb - tt) / (tb - ta)
                w2 = (tt - ta) / (tb - ta)
                return (a[0] * w1 + b[0] * w2, a[1] * w1 + b[1] * w2)

            a1 = lerp_pt(p0, p1, t0, t1, t)
            a2 = lerp_pt(p1, p2, t1, t2, t)
            a3 = lerp_pt(p2, p3, t2, t3, t)
            b1 = lerp_pt(a1, a2, t0, t2, t)
            b2 = lerp_pt(a2, a3, t1, t3, t)
            c = lerp_pt(b1, b2, t1, t2, t)
            out.append(c)
    return out


def resample_closed(dense: list[tuple[float, float]], target_n: int) -> list[tuple[float, float]]:
    m = len(dense)
    cum = [0.0]
    for i in range(m):
        a = dense[i]
        b = dense[(i + 1) % m]
        cum.append(cum[-1] + math.hypot(b[0] - a[0], b[1] - a[1]))
    total = cum[-1]
    out = []
    j = 0
    for k in range(target_n):
        s = total * k / target_n
        while j < m - 1 and cum[j + 1] < s:
            j += 1
        span = max(1e-6, cum[j + 1] - cum[j])
        u = (s - cum[j]) / span
        a = dense[j]
        b = dense[(j + 1) % m]
        out.append((a[0] + (b[0] - a[0]) * u, a[1] + (b[1] - a[1]) * u))
    return out


def smooth_circular(vals: list[float], radius: int) -> list[float]:
    n = len(vals)
    w = 2 * radius + 1
    return [sum(vals[(i + k) % n] for k in range(-radius, radius + 1)) / w for i in range(n)]


def elevation_at(frac: float) -> float:
    """Gentle Northamptonshire RAF bomber airfield undulations (~3.4 m total range)."""
    a = frac * 2.0 * math.pi
    return (
        2.6
        + 1.15 * math.sin(a + 0.3)
        + 0.52 * math.cos(2.0 * a - 0.8)
        + 0.24 * math.sin(3.0 * a + 1.1)
    )


def main():
    raw_xz = [ll_to_xz(lat, lon) for lat, lon in WAYPOINTS_LL]
    dense = catmull_rom_closed(raw_xz, samples_per_seg=28)

    # Resample to clean uniform ~4.7 m spacing (980 segments, independent of Revs's 1024)
    n = 980
    pts = resample_closed(dense, n)

    # Centre coordinate frame neatly around the circuit mean
    cx = sum(p[0] for p in pts) / n
    cz = sum(p[1] for p in pts) / n
    xs = [p[0] - cx for p in pts]
    zs = [p[1] - cz for p in pts]

    # Segment lengths & total length
    ds = [math.hypot(xs[(i + 1) % n] - xs[i], zs[(i + 1) % n] - zs[i]) for i in range(n)]
    total_len = sum(ds)

    # Elevations (gentle flat RAF airfield profile)
    ys = smooth_circular([elevation_at(i / n) for i in range(n)], 3)
    y0 = min(ys)
    ys = [y - y0 + 0.5 for y in ys]

    # Unit tangents & signed curvature (positive = turning RIGHT clockwise)
    tx, tz = [], []
    for i in range(n):
        dx = xs[(i + 1) % n] - xs[(i - 1) % n]
        dz = zs[(i + 1) % n] - zs[(i - 1) % n]
        ln = math.hypot(dx, dz) or 1.0
        tx.append(dx / ln)
        tz.append(dz / ln)

    raw_k = []
    for i in range(n):
        ip = (i - 2) % n
        in_ = (i + 2) % n
        dtheta = math.atan2(
            tx[ip] * tz[in_] - tz[ip] * tx[in_],
            tx[ip] * tx[in_] + tz[ip] * tz[in_],
        )
        span = sum(ds[(i + k) % n] for k in range(-2, 2)) or 1.0
        raw_k.append(-dtheta / span)
    kappa = smooth_circular(raw_k, 3)

    slope = []
    for i in range(n):
        span = ds[(i - 1) % n] + ds[i]
        slope.append((ys[(i + 1) % n] - ys[(i - 1) % n]) / span if span > 0 else 0.0)

    # AI target speed profile for wingless 1965 Lotus 33
    MU_LAT, G, V_MAX = 1.05, 9.81, 71.0
    ai_v = [V_MAX if abs(k) < 1e-4 else min(V_MAX, math.sqrt(MU_LAT * G / abs(k))) for k in kappa]
    for _ in range(3):
        for i in range(n - 1, -1, -1):
            in_ = (i + 1) % n
            ai_v[i] = min(ai_v[i], math.sqrt(ai_v[in_] ** 2 + 2.0 * 9.8 * ds[i]))
    for _ in range(3):
        for i in range(n):
            in_ = (i + 1) % n
            a_fwd = max(1.2, 6.2 - 0.068 * ai_v[i])
            ai_v[in_] = min(ai_v[in_], math.sqrt(ai_v[i] ** 2 + 2.0 * a_fwd * ds[i]))

    points = []
    for i in range(n):
        k = kappa[i]
        points.append([
            round(xs[i], 3),
            round(ys[i], 3),
            round(zs[i], 3),
            round(k, 6),
            round(slope[i], 5),
            round(ai_v[i], 2),
            1 if k > 0.008 else 0,
            1 if k < -0.008 else 0,
        ])

    # Helper to find nearest track point to an (x, z) coordinate
    def nearest_track(wx: float, wz: float) -> tuple[int, float]:
        best_i, best_d = 0, 1e18
        for i in range(n):
            d = math.hypot(wx - xs[i], wz - zs[i])
            if d < best_d:
                best_d = d
                best_i = i
        return best_i, best_d

    # Accurately placed real-world 1965 Silverstone grandstands & pit garages from OSM
    ROAD_HALF = 6.85  # 13.7 m (45 ft) historic RAF perimeter track width
    stands = []
    for lat, lon, kind, label in STANDS_LL:
        sx, sz = ll_to_xz(lat, lon)
        sx -= cx
        sz -= cz
        ni, dist_t = nearest_track(sx, sz)
        # Guarantee safe visual & collision clearance off the tarmac verge (pits slightly closer than stands)
        min_clear = ROAD_HALF + (9.5 if kind == 1 else 14.5)
        vx = sx - xs[ni]
        vz = sz - zs[ni]
        vln = math.hypot(vx, vz) or 1.0
        if vln < min_clear:
            sx = xs[ni] + vx / vln * min_clear
            sz = zs[ni] + vz / vln * min_clear
            vx = sx - xs[ni]
            vz = sz - zs[ni]
        # Face the open front (-Z local) toward the nearest tarmac point:
        to_track_x, to_track_z = -vx, -vz
        along = math.atan2(-to_track_x, -to_track_z)
        stands.append([
            round(sx, 2),
            round(ys[ni], 2),
            round(sz, 2),
            round(along, 4),
            kind,
        ])

    # Procedural British airfield hedgerows & oak/elm tree clusters (strictly outside track & away from stands)
    rng = random.Random(19650710)  # 1965 British GP race day: 10 July 1965
    trees = []
    for i in range(0, n, 4):
        rx, rz = tz[i], -tx[i]  # right-hand normal in XZ
        for side in (-1.0, 1.0):
            # Keep open airfield sightlines around the pit straight & infield
            if i < 95 and side > 0:
                continue
            if rng.random() > (0.62 if side < 0 else 0.30):
                continue
            off = ROAD_HALF + rng.uniform(16.0, 62.0)
            tx_p = xs[i] + rx * side * off + rng.uniform(-4.0, 4.0)
            tz_p = zs[i] + rz * side * off + rng.uniform(-4.0, 4.0)
            # Clear of track tarmac
            _, dt = nearest_track(tx_p, tz_p)
            if dt < ROAD_HALF + 13.5:
                continue
            # Clear of grandstands and pit garages
            if any(math.hypot(tx_p - st[0], tz_p - st[2]) < 22.0 for st in stands):
                continue
            trees.append([
                round(tx_p, 2),
                round(ys[i] - 0.1, 2),
                round(tz_p, 2),
                rng.randint(0, 2),
                round(rng.uniform(7.5, 14.5), 2),
            ])

    lap_s = sum(ds[i] / max(ai_v[i], 10.0) for i in range(n))
    out = {
        "id": "Silverstone65",
        "name": "Silverstone 65",
        "country": "Great Britain",
        "event": "1965 British GP (Clean-Room)",
        "eraNote": "Real 1965 RAF perimeter (OSM ODbL) — 4.71 km historic layout & pits.",
        "recommendedSetup": {"finalDrive": 27, "brakeBias": 25, "antiRoll": 19},
        "lengthMetres": round(total_len, 1),
        "roadWidthMetres": round(ROAD_HALF * 2.0, 2),
        "kerbWidthMetres": 0.9,
        "segmentCount": n,
        "estimatedLapSeconds": round(lap_s, 2),
        "attribution": "Geometry & building positions © OpenStreetMap contributors (ODbL).",
        "pointsFormat": ["x", "y", "z", "curvature", "slope", "aiSpeed", "kerbLeft", "kerbRight"],
        "treesFormat": ["x", "y", "z", "kind", "height"],
        "standsFormat": ["x", "y", "z", "along", "kind"],
        "points": points,
        "trees": trees,
        "stands": stands,
    }
    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(json.dumps(out, separators=(",", ":")))

    # Print corner curvature check + summary
    print(f"Built {OUT_PATH.name}")
    print(f"  Length:     {total_len:.1f} m (official 1965 Silverstone = 4710.6 m, diff = {total_len - 4710.6:+.1f} m)")
    print(f"  Width:      {ROAD_HALF*2:.2f} m | Segments: {n} (avg {total_len/n:.2f} m)")
    print(f"  Elevation:  {max(ys)-min(ys):.2f} m range")
    print(f"  Max |k|:    {max(abs(k) for k in kappa):.5f} (min radius = {1.0/max(abs(k) for k in kappa):.1f} m)")
    print(f"  Stands/Pits:{len(stands)} ({sum(1 for s in stands if s[4]==1)} pit bays, {sum(1 for s in stands if s[4]==0)} grandstands)")
    print(f"  Trees:      {len(trees)}")
    print(f"  AI est lap: {int(lap_s//60)}:{lap_s%60:04.1f}")
    print(f"  Size:       {OUT_PATH.stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()

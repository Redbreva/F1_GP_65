#!/usr/bin/env python3
"""
Clean-room generator for the three historic 1960s British F1 comparison circuits:
  - BrandsHatch64.json  (1964 British GP layout, OSM ODbL)
  - OultonPark63.json   (1963 International Gold Cup, pre-Hislop's chicane, OSM ODbL)
  - Snetterton63.json   (1963 Lombank Trophy outer airfield loop, OSM ODbL)

Input raw OSM JSON files are fetched from Overpass API (© OpenStreetMap contributors, ODbL —
https://www.openstreetmap.org/copyright). Zero data from BBC Micro Revs or Acornsoft is used.
"""
import json
import math
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "Sources" / "F1GP65Core" / "Resources" / "Tracks"


def smooth_circular(vals: list[float], radius: int) -> list[float]:
    n = len(vals)
    w = 2 * radius + 1
    return [sum(vals[(i + k) % n] for k in range(-radius, radius + 1)) / w for i in range(n)]


def resample_closed(raw: list[tuple[float, float]], target_n: int) -> list[tuple[float, float]]:
    m = len(raw)
    cum = [0.0]
    for i in range(m):
        a, b = raw[i], raw[(i + 1) % m]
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
        a, b = raw[j], raw[(j + 1) % m]
        out.append((a[0] + (b[0] - a[0]) * u, a[1] + (b[1] - a[1]) * u))
    return out


def catmull_rom_closed(pts: list[tuple[float, float]], samples_per_seg: int = 8) -> list[tuple[float, float]]:
    n = len(pts)
    out = []
    for i in range(n):
        p0, p1, p2, p3 = pts[(i - 1) % n], pts[i], pts[(i + 1) % n], pts[(i + 2) % n]

        def tn(ti, a, b):
            return ti + max(1e-3, math.hypot(b[0] - a[0], b[1] - a[1])) ** 0.5

        t0 = 0.0
        t1 = tn(t0, p0, p1)
        t2 = tn(t1, p1, p2)
        t3 = tn(t2, p2, p3)
        for j in range(samples_per_seg):
            t = t1 + (t2 - t1) * (j / samples_per_seg)

            def lp(a, b, ta, tb):
                d = max(1e-6, tb - ta)
                return (a[0] * (tb - t) / d + b[0] * (t - ta) / d,
                        a[1] * (tb - t) / d + b[1] * (t - ta) / d)

            a1, a2, a3 = lp(p0, p1, t0, t1), lp(p1, p2, t1, t2), lp(p2, p3, t2, t3)
            b1, b2 = lp(a1, a2, t0, t2), lp(a2, a3, t1, t3)
            out.append(lp(b1, b2, t1, t2))
    return out


def dedup(pts: list[tuple[float, float]], min_d: float = 3.0) -> list[tuple[float, float]]:
    out = [pts[0]]
    for p in pts[1:]:
        if math.hypot(p[0] - out[-1][0], p[1] - out[-1][1]) >= min_d:
            out.append(p)
    if len(out) > 2 and math.hypot(out[-1][0] - out[0][0], out[-1][1] - out[0][1]) < min_d:
        out.pop()
    return out


def build_track(
    osm_dir: Path,
    osm_file: str,
    stands_file: str,
    lat0: float,
    lon0: float,
    chain: list[tuple[int, bool]],
    track_id: str,
    name: str,
    event: str,
    era_note: str,
    setup: dict,
    road_width: float,
    elev_fn,
    mu_lat: float,
    seed: int,
    tree_density: float,
    extra_stands_ll: list[tuple[float, float, int]] = (),
):
    m_lat = 111268.0
    m_lon = 111320.0 * math.cos(math.radians(lat0))

    def xz(lat: float, lon: float) -> tuple[float, float]:
        return ((lon - lon0) * m_lon, (lat - lat0) * m_lat)

    d = json.loads((osm_dir / osm_file).read_text())
    ways = {e["id"]: e for e in d["elements"] if "geometry" in e}

    raw = []
    for wid, rev in chain:
        g = ways[wid]["geometry"]
        if rev:
            g = list(reversed(g))
        for p in g:
            raw.append(xz(p["lat"], p["lon"]))

    # Thin slightly for clean centripetal spline without micro-kinks from OSM node jitter
    ctrl = dedup(raw, min_d=9.0)
    dense = catmull_rom_closed(ctrl, samples_per_seg=10)

    # Resample to uniform ~4.6 m spacing
    est_len = sum(math.hypot(dense[(i + 1) % len(dense)][0] - dense[i][0],
                             dense[(i + 1) % len(dense)][1] - dense[i][1]) for i in range(len(dense)))
    n = max(650, min(1100, int(round(est_len / 4.6))))
    pts = resample_closed(dense, n)

    cx = sum(p[0] for p in pts) / n
    cz = sum(p[1] for p in pts) / n
    xs = [p[0] - cx for p in pts]
    zs = [p[1] - cz for p in pts]

    ds = [math.hypot(xs[(i + 1) % n] - xs[i], zs[(i + 1) % n] - zs[i]) for i in range(n)]
    total_len = sum(ds)

    ys = smooth_circular([elev_fn(i / n) for i in range(n)], 5)
    y0 = min(ys)
    ys = [y - y0 + 0.5 for y in ys]

    tx, tz = [], []
    for i in range(n):
        dx = xs[(i + 1) % n] - xs[(i - 1) % n]
        dz = zs[(i + 1) % n] - zs[(i - 1) % n]
        ln = math.hypot(dx, dz) or 1.0
        tx.append(dx / ln)
        tz.append(dz / ln)

    # Signed curvature (+ = clockwise right turn)
    raw_k = []
    for i in range(n):
        ip, in_ = (i - 2) % n, (i + 2) % n
        dtheta = math.atan2(tx[ip] * tz[in_] - tz[ip] * tx[in_],
                            tx[ip] * tx[in_] + tz[ip] * tz[in_])
        span = sum(ds[(i + k) % n] for k in range(-2, 2)) or 1.0
        raw_k.append(-dtheta / span)
    kappa = smooth_circular(raw_k, 3)

    slope = []
    for i in range(n):
        span = ds[(i - 1) % n] + ds[i]
        slope.append((ys[(i + 1) % n] - ys[(i - 1) % n]) / span if span > 0 else 0.0)

    # AI target speed profile
    G, V_MAX = 9.81, 71.0
    ai_v = [V_MAX if abs(k) < 1e-4 else min(V_MAX, math.sqrt(mu_lat * G / abs(k))) for k in kappa]
    for _ in range(3):
        for i in range(n - 1, -1, -1):
            in_ = (i + 1) % n
            ai_v[i] = min(ai_v[i], math.sqrt(ai_v[in_] ** 2 + 2.0 * 9.5 * ds[i]))
    for _ in range(3):
        for i in range(n):
            in_ = (i + 1) % n
            a_fwd = max(1.2, 6.2 - 0.068 * ai_v[i])
            ai_v[in_] = min(ai_v[in_], math.sqrt(ai_v[i] ** 2 + 2.0 * a_fwd * ds[i]))

    points = []
    for i in range(n):
        k = kappa[i]
        points.append([
            round(xs[i], 3), round(ys[i], 3), round(zs[i], 3),
            round(k, 6), round(slope[i], 5), round(ai_v[i], 2),
            1 if k > 0.009 else 0, 1 if k < -0.009 else 0,
        ])

    def nearest_track(wx: float, wz: float) -> tuple[int, float]:
        best_i, best_d = 0, 1e18
        for i in range(n):
            dist = math.hypot(wx - xs[i], wz - zs[i])
            if dist < best_d:
                best_d, best_i = dist, i
        return best_i, best_d

    # Stands & 1960s pit garages from OSM buildings + period pit-row positions
    half_w = road_width * 0.5
    stands = []
    sd = json.loads((osm_dir / stands_file).read_text())
    for e in sd["elements"]:
        t = e.get("tags", {})
        g = e.get("geometry", [])
        if len(g) < 3:
            continue
        if t.get("building") != "grandstand":
            continue
        lat = sum(p["lat"] for p in g) / len(g)
        lon = sum(p["lon"] for p in g) / len(g)
        sx, sz = xz(lat, lon)
        sx -= cx; sz -= cz
        ni, _ = nearest_track(sx, sz)
        # Skip duplicate very-close stands (< 24 m apart)
        if any(math.hypot(sx - st[0], sz - st[2]) < 24.0 for st in stands):
            continue
        vx, vz = sx - xs[ni], sz - zs[ni]
        vln = math.hypot(vx, vz) or 1.0
        min_c = half_w + 15.5
        if vln < min_c:
            sx, sz = xs[ni] + vx / vln * min_c, zs[ni] + vz / vln * min_c
            vx, vz = sx - xs[ni], sz - zs[ni]
        along = math.atan2(vx, vz) # front -Z faces track
        stands.append([round(sx, 2), round(ys[ni], 2), round(sz, 2), round(along, 4), 0])

    for lat, lon, kind in extra_stands_ll:
        sx, sz = xz(lat, lon)
        sx -= cx; sz -= cz
        ni, _ = nearest_track(sx, sz)
        vx, vz = sx - xs[ni], sz - zs[ni]
        vln = math.hypot(vx, vz) or 1.0
        min_c = half_w + (10.5 if kind == 1 else 15.5)
        if vln < min_c:
            sx, sz = xs[ni] + vx / vln * min_c, zs[ni] + vz / vln * min_c
            vx, vz = sx - xs[ni], sz - zs[ni]
        along = math.atan2(vx, vz)
        stands.append([round(sx, 2), round(ys[ni], 2), round(sz, 2), round(along, 4), kind])

    # Procedural British trees placed strictly outside verges (>= half_w + 12.6 m) & clear of stands
    rng = random.Random(seed)
    trees = []
    for i in range(0, n, 4):
        rx, rz = tz[i], -tx[i]
        for side in (-1.0, 1.0):
            if rng.random() > tree_density:
                continue
            off = half_w + rng.uniform(13.2, 54.0)
            tx_p = xs[i] + rx * side * off + rng.uniform(-3.0, 3.0)
            tz_p = zs[i] + rz * side * off + rng.uniform(-3.0, 3.0)
            ni, dt = nearest_track(tx_p, tz_p)
            if dt < half_w + 12.6:
                continue
            if any(math.hypot(tx_p - st[0], tz_p - st[2]) < 22.0 for st in stands):
                continue
            trees.append([round(tx_p, 2), round(ys[ni] - 0.1, 2), round(tz_p, 2),
                          rng.randint(0, 3), round(rng.uniform(7.5, 15.0), 2)])

    lap_s = sum(ds[i] / max(ai_v[i], 10.0) for i in range(n))
    out = {
        "id": track_id,
        "name": name,
        "country": "Great Britain",
        "event": event,
        "eraNote": era_note,
        "recommendedSetup": setup,
        "lengthMetres": round(total_len, 1),
        "roadWidthMetres": round(road_width, 2),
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
    dest = OUT_DIR / f"{track_id}.json"
    dest.write_text(json.dumps(out, separators=(",", ":")))
    print(f"Built {dest.name:20s} | len={total_len:6.1f}m | w={road_width:4.1f}m | elev={max(ys)-min(ys):4.1f}m | "
          f"segs={n} | stands={len(stands)} (pits={sum(1 for s in stands if s[4]==1)}) | trees={len(trees)} | est={int(lap_s//60)}:{lap_s%60:04.1f}")


def main():
    osm_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("/tmp/osm")

    # 1. Brands Hatch 64 — exact OSM GP loop + dramatic Kent amphitheatre elevation (~32 m)
    def brands_elev(f: float) -> float:
        # Start/Brabham crest -> plunge Paddock Hill (0.10-0.16) -> climb Druids (0.20-0.25)
        # -> plunge Graham Hill -> Cooper (0.30-0.38) -> climb Hawthorn (0.44-0.58)
        # -> drop Dingle Dell (0.68-0.78) -> climb Stirling's/Clearways (0.80-0.96)
        a = f * 2.0 * math.pi
        return (
            20.0
            + 9.5 * math.cos(a - 0.15)
            - 7.0 * math.exp(-((f - 0.16) / 0.055) ** 2)
            + 6.5 * math.exp(-((f - 0.25) / 0.045) ** 2)
            - 6.0 * math.exp(-((f - 0.36) / 0.055) ** 2)
            + 7.5 * math.exp(-((f - 0.56) / 0.075) ** 2)
            - 8.0 * math.exp(-((f - 0.72) / 0.060) ** 2)
        )

    build_track(
        osm_dir, "brands_osm.json", "brands_stands_osm.json",
        51.356, 0.262,
        [
            (25805012, False), (25804653, False), (171570161, False), (25804669, False),
            (171570167, False), (25804846, False), (25804824, False), (25804875, False),
            (820329314, False), (171570164, False), (25804935, False), (171570162, False),
            (4906929, False), (25804993, False), (25804999, False), (25805047, False),
            (171570163, False), (25805049, False), (171570165, False), (25805072, False),
            (171570251, False), (171570252, False), (820329315, False), (25804641, False),
            (171570166, False),
        ],
        "BrandsHatch64", "Brands Hatch 64", "1964 British GP (Clean-Room)",
        "Kent amphitheatre GP loop (OSM ODbL) — dramatic elevation drops.",
        {"finalDrive": 18, "brakeBias": 24, "antiRoll": 21},
        10.2, brands_elev, 1.04, 19640711, 0.72,
        extra_stands_ll=[
            # 1964 pit garages on inside (south) of Brabham Straight
            (51.35982, 0.25915, 1),
            (51.36005, 0.25985, 1),
            (51.36028, 0.26055, 1),
            # Hailwoods / Paddock Hill Grandstand (outside north)
            (51.36102, 0.26120, 0),
        ],
    )

    # 2. Oulton Park 63 — pre-Hislop's chicane International circuit + Cheshire parkland undulations (~22 m)
    def oulton_elev(f: float) -> float:
        a = f * 2.0 * math.pi
        return (
            14.0
            + 5.2 * math.cos(a - 0.1)
            - 6.8 * math.exp(-((f - 0.24) / 0.065) ** 2)   # plunge Cascades toward lake
            + 4.5 * math.exp(-((f - 0.56) / 0.070) ** 2)   # climb Hilltop -> Knickerbrook
            + 6.2 * math.exp(-((f - 0.72) / 0.065) ** 2)   # Clay Hill rise
            - 3.5 * math.exp(-((f - 0.90) / 0.050) ** 2)   # Deer Leap dip
        )

    build_track(
        osm_dir, "oulton_osm.json", "oulton_stands_osm.json",
        53.177, -2.615,
        [
            (820427227, False), (820427217, False), (820427218, False), (820427219, False),
            (820427212, False), (820427210, False), (21831735, False), (820427211, False),
            (820427206, False), (820427207, False), (820427208, False), (820427202, False),
            # Pre-1990 fast run skipping Hislop's chicane straight to Knickerbrook
            (820427213, False), (820427214, False), (820427216, False), (820427215, False),
            (820427224, False), (820427225, False), (820427222, False), (820427223, False),
            (820427226, False), (820427220, False), (820427221, False),
        ],
        "OultonPark63", "Oulton Park 63", "1963 Gold Cup (Clean-Room)",
        "Cheshire parkland (OSM ODbL) — pre-chicane International layout.",
        {"finalDrive": 19, "brakeBias": 23, "antiRoll": 20},
        9.4, oulton_elev, 1.04, 19630921, 0.78,
        extra_stands_ll=[
            # 1963 pits & paddock on inside (west) of Pit Straight / Old Hall approach
            (53.17955, -2.61298, 1),
            (53.17905, -2.61278, 1),
            (53.17855, -2.61258, 1),
            # Lodge / Old Hall spectator grandstands
            (53.17890, -2.61190, 0),
            (53.18285, -2.61320, 0),
            (53.17045, -2.61085, 0),
        ],
    )

    # 3. Snetterton 63 — fast flat Norfolk RAF airfield perimeter loop (clockwise: Senna -> Riches -> Bentley -> Coram)
    def snet_elev(f: float) -> float:
        a = f * 2.0 * math.pi
        return 2.0 + 0.85 * math.sin(a + 0.4) + 0.35 * math.cos(2.0 * a)

    build_track(
        osm_dir, "snetterton_osm.json", "snetterton_stands_osm.json",
        52.464, 0.948,
        [
            (159636496, False), (159636490, False), (159636493, False), (159636492, False),
            (161975517, False), (159636489, False), (159636497, False), (232356871, False),
            (232356864, False), (145755937, False), (159636487, False), (159636494, False),
            (159636488, False), # smooth sweep directly from Coram back onto Senna Straight
        ],
        "Snetterton63", "Snetterton 63", "1963 Lombank Trophy (Clean-Room)",
        "Norfolk RAF airfield loop (OSM ODbL) — fast sweeping Coram.",
        {"finalDrive": 24, "brakeBias": 24, "antiRoll": 19},
        10.4, snet_elev, 1.05, 19630330, 0.46,
        extra_stands_ll=[
            # 1963 pit lane garages along north side of Home / Senna Straight
            (52.46385, 0.94420, 1),
            (52.46380, 0.94500, 1),
            (52.46375, 0.94580, 1),
            # Spectator stands near Start/Finish & Coram
            (52.46300, 0.94520, 0),
            (52.46355, 0.95580, 0),
        ],
    )
    # Shift Snetterton63 start/finish index to the middle of Senna Straight beside the 1963 pit garages
    sn_path = OUT_DIR / "Snetterton63.json"
    sn = json.loads(sn_path.read_text())
    n_sn = len(sn["points"])
    shift = int(n_sn * 0.115)  # ~365 m down Senna Straight beside pits
    sn["points"] = sn["points"][shift:] + sn["points"][:shift]
    sn_path.write_text(json.dumps(sn, separators=(",", ":")))
    print(f"Shifted Snetterton63 start/finish to pit straight (idx={shift})")


if __name__ == "__main__":
    main()

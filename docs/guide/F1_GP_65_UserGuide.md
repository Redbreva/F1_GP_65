---
title: F1 GP 65
subtitle: Historic Formula 1 Simulator — User Guide
cover: ../05_silverstone65.png
cover_alt: 1965 Lotus 33 cockpit view with live bullet mirrors on Silverstone 65
palette: 0E3B21 1E6B3C E6F0E8
---

A standalone, **Hi-Res-only** mid-1960s Formula 1 simulator for macOS, built around the **1965 Lotus 33** (*Caledonia 33 Climax V8* in British Racing Green and yellow) with real-time **Apple Metal 3D PBR** graphics, live spun-chrome bullet rear-view mirrors, procedural V8 audio, and PS5 DualSense / Xbox controller support with rumble.

There is no Classic 8-bit mode and zero external downloads required — everything runs natively on Apple silicon (macOS 14 or later) in a freely resizable widescreen window.

# About F1 GP 65

Inspired by the golden 1.5-litre Formula 1 era, **F1 GP 65** models a wingless 1965 Grand Prix car running on narrow Dunlop R6 bias-ply tyres:

- **120 Hz floating-point physics:** Zero aerodynamic downforce, slim monocoque quadratic drag, progressive four-wheel drift, longitudinal nose-dive under braking and squat under acceleration, clutch slip (non-stalling Reverse to 1st shifts), stall-in-gear protection, and stalled-car clip damping.
- **Coventry Climax FWMV Mk VI V8:** 1.5-litre 4-valve 90° V8 (~212 bhp @ 10,300 rpm, ~161 Nm @ 8,900 rpm, ~158 mph top speed) with a warm procedural harmonic V8 exhaust synth, starter motor, and stereo Doppler-shifted rival engines.
- **Apple Metal 3D PBR renderer:** Cook-Torrance GGX shading with clearcoat lacquer, 2048×2048 PCF soft shadows, continuous rolling countryside heightfield terrain, **unique lighting, sky, cloud, fence, tree, and grandstand/pit-garage themes for every circuit**, solid catch fences (`15 m`), solid multi-species trees (`≥ 12.2 m` off-track), and live orbiting showroom menus.
- **Authentic Lotus 33 cockpit & live mirrors:** Low reclined bathtub viewpoint, enclosed British Racing Green monocoque side coamings with riveted alloy inner walls, curved translucent Perspex wrap-around windscreen, **sculpted spun-chrome Raydyot bullet mirrors with live `384×384` rear-view reflections**, oxblood leather 3-spoke steering wheel in front of the curved crackle-black dash, front-and-centre Smiths tachometer rotated so the **10,200 rpm** redline points straight up at **12 o'clock**, Dymo-labelled lamps and toggles (`OIL`, `IGN`, `SHIFT`, `BRK`, `PUMP`), and a **Practice-only skid-icon `GRIP` warning bulb**. The entire cockpit bounces rigidly together over kerbs, grass, and impacts.
- **DualSense / Xbox rumble:** Overlapping one-shot CoreHaptics pulses for amber/red G-force grip warnings (synced to the `GRIP` skid bulb), rhythmic kerb chatter, grass bumps, and solid fence/tree impacts.
- **Pure Pursuit Demo Run (`F7`):** Speed-adaptive auto-driver with full kinematic braking lookahead, yaw damping, slide throttle feathering, and clean gear changes across all four circuits.

\pagebreak

# Gallery

| ![Title showroom](../01_title.png) | ![Select Circuit (4 clean-room tracks)](../04_tracks_menu.png) |
|---|---|
| ![The Pits setup sliders](../02_pits_wide.png) | ![Silverstone 65 cockpit & live mirrors](../05_silverstone65.png) |
| ![Brands Hatch 64 Surtees — live mirrors with rivals](../07_brands64_surtees_mirrors.png) | ![Silverstone 65 chase camera](../06_silverstone65_chase.png) |
| ![Oulton Park 63 — white estate railings & morning mist](../08_oulton63.png) | ![Snetterton 63 — concrete/steel rails & hangar pits](../09_snetterton63.png) |

\pagebreak

# Clean-Room Historic Circuits

All four circuits are built independently from **OpenStreetMap** geometry and building footprints (**© OpenStreetMap contributors, ODbL** — https://www.openstreetmap.org/copyright). Each circuit has its own time-of-day sunlight, sky mood, cloud cover, fence style, tree species mix, and grandstand/pit-garage architecture:

| Circuit | Length | Width | Visual Theme & 1960s Layout | Recommended Setup |
|---|---|---|---|---|
| **Silverstone 65** | 4.71 km | 13.7 m | High-summer RAF airfield, brown 3-rail timber fence, brick pit garages | `27 / 25 / 19` |
| **Brands Hatch 64** | 3.90 km | 10.2 m | Golden late-afternoon Kent amphitheatre (`20.8 m` hills), green MSV rails, dense woodland | `18 / 24 / 21` |
| **Oulton Park 63** | 4.30 km | 9.4 m | Crisp misty morning Cheshire parkland (pre-chicane), white estate railings, red-brick stands | `19 / 23 / 20` |
| **Snetterton 63** | 3.19 km | 10.4 m | Brisk silver-blue Norfolk RAF airfield, concrete/steel perimeter rails, hangar pit bays | `24 / 24 / 19` |

*Unscaled real GPS footprints are preserved (`Brands Hatch 64`: `3.90 km` vs `4.265 km` pre-1976; `Oulton Park 63`: `4.30 km` vs `4.443 km` in 1963).*

# Dashboard & Warning Bulbs

The curved crackle-black Lotus 33 instrument panel sits **behind** the turning 3D oxblood leather steering wheel:

- **Centre — Smiths Tachometer (`RPM ×1000`):** Primary hero dial, rotated so the **10,200 rpm** redline / optimal upshift zone points straight up at **12 o'clock** (marked with a red triangle). A compact peripheral RPM bar sits directly underneath.
- **Left — Smiths Speedometer (`MPH`):** Secondary dial reading `0–180 mph` with crisp digital readout.
- **Right — Ivory Gear Badge (`GEAR`):** Bold `R`, `N`, or `1–5` numeral.
- **`OIL` bulb & `IGN` toggle:** Red when stopped or stalled; glowing green when running.
- **`SHIFT` bulb:** Amber from `9,400 rpm`, bright red from `10,100 rpm`.
- **`BRK` bulb & `PUMP` toggle:** Glows amber while braking above 15%.
- **`GRIP` skid-icon bulb (Practice only):** Round traction-control warning bulb showing a car over wavy skid marks. Dim below `72%` of available grip, **amber** `72–89%`, bright **red** `≥ 90%` (inactive below 12 mph, hidden in Qualifying and Race).

\pagebreak

# Car Setup Guide (The Three Pit Sliders)

A 1965 Formula 1 car has **no wings** and **no ground effect** — every corner relies purely on mechanical tyre grip and balance. In **The Pits** (or press **`F4`** while driving), three sliders (`1–40`, saved automatically per circuit; press **`R`** or **`Y`/`Triangle`** to reset to recommended) tailor the car:

## 1. Final Drive (`1` SHORT ↔ `40` TALL)

Changes the crown-wheel-and-pinion ratio multiplying all five forward gears.

- **Lower (`1–14`, SHORT):** Punchier exit torque out of hairpins and uphill climbs, hitting redline earlier on long straights.
- **Standard (`20`, MEDIUM):** Balanced spread reaching roughly **154 mph** at redline (drag-limited ~158 mph).
- **Higher (`28–40`, TALL):** Longer gears and extra straight-line headroom for fast airfield straights.

*Tip:* Watch 5th gear at the end of the longest straight — if you hit `10,300–10,600 rpm` early, slide **RIGHT** (`+2` to `+4`); if you stay below `9,200 rpm`, slide **LEFT** (`-2` to `-4`).

## 2. Brake Bias (`1` = 50% Front ↔ `40` = 70% Front)

Splits braking force between the front and rear Dunlop tyres. Under heavy braking, weight dives onto the front axle.

- **Lower (`50–56%` front):** More rear bite helps rotate the nose on trail-braking, but risks tail instability under hard straight-line braking.
- **Standard (`24`, ~`60%` front):** Stable, confident balance for the 40/60 mid-engined chassis.
- **Higher (`64–70%` front):** Rock-steady braking from high speed into big stops (Stowe, Paddock Hill Bend), with gentler turn-in while still on the brake.

*Tip:* If the rear steps out under straight-line braking, nudge **RIGHT** (`+2` to `+3`). If the nose feels reluctant to turn in under braking, nudge **LEFT** (`-2` to `-3`).

## 3. Anti-Roll Balance (`1` LOOSE ↔ `40` UNDERSTEER)

Adjusts front-vs-rear roll stiffness and lateral grip balance through the progressive bias-ply drift.

- **Lower (`1–14`, LOOSE / AGILE):** Sharper turn-in and livelier rotation on throttle; rewards smooth counter-steering.
- **Standard (`20`, BALANCED):** Neutral four-wheel drift near the grip limit.
- **Higher (`28–40`, STABLE / UNDERSTEER):** Plants the rear tyres on power exits and over crests, trading a little mid-corner bite for calm predictability.

*Tip:* If you keep fighting power-on slides, move **RIGHT** (`+2` to `+4`). If the front washes wide past apexes at sensible speed, move **LEFT** (`-2` to `-4`).

\pagebreak

# Controls

| Action | Keyboard | Controller (PS5 DualSense / Xbox) |
|---|---|---|
| Throttle | `S` or `↑` | `R2` / `RT` |
| Brake | `A` or `↓` | `L2` / `LT` |
| Steer | `L` `;` or `←` `→` (`Space` = full lock) | Left stick |
| Gear up / down | `Q` / `Tab` | `R1`/`RB` or `Circle`/`B` (up), `L1`/`LB` or `Square`/`X` (down) |
| Starter motor | `T` (hold ~0.7 s to catch) | `Y` / `Triangle` |
| Camera view | `V` (Cockpit / Chase) | — |
| Pause | `F2` or `P` | `Options` / `Menu` (`Cross`/`A` resumes) |
| Sound on / off | `F3` | — |
| Pit setup (3 sliders) | `F4` (or `Esc`) | D-pad / stick (`Y`/`Triangle` resets to recommended) |
| Racing line (Practice) | `F5`, `C`, or `R` | D-pad `↑` |
| Track map | `F6` or `M` | D-pad `↓` |
| Watch Demo lap | `F7` | — |
| Keyboard / Pad | `F8` | — |
| End Qualifying / Retire | `F9` | — |
| Full screen | `F10` or `⌘F` | — |
| Change Track | `F11` or `⌘T` | — |
| Clean View (hide HUD) | `F12` | — |

In **The Pits**, use `↑`/`↓` to select a slider, `←`/`→` to adjust (`⇧` for steps of 5), **`R`** or **`Y`/`Triangle`** for the circuit's recommended baseline, and `Space`, `Return`, or `Cross`/`A` to head out onto the track.

## Licence, Attribution & Notes

- **Source code:** MIT License — © 2026–2027 Mark Bright.
- **Track data:** Derived independently from OpenStreetMap (**© OpenStreetMap contributors**), licensed under the Open Data Commons Open Database License (ODbL): https://www.openstreetmap.org/copyright
- **Gatekeeper:** Ad hoc signed rather than notarised. On first launch, right-click **F1 GP 65.app** and choose **Open**, or allow it in **System Settings › Privacy & Security**.
- **Crashes & Stalls:** Hitting the solid catch fence or a solid tree trunk resets the car gently inside the verge in **Neutral**. Stalls keep your selected gear; shifting between **Reverse**, **Neutral**, and **1st** slips smoothly without stalling, and stalled cars do not keep spinning if clipped on full lock.

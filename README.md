# F1 GP 65

**[▶ Play in Browser (WebGL2)](https://redbreva.github.io/F1_GP_65/)** · [Download macOS App (Releases)](https://github.com/Redbreva/F1_GP_65/releases/latest)

A standalone, **Hi-Res-only** mid-1960s Grand Prix simulator for macOS and modern browsers (WebGL2 + Web Audio + Gamepad API), inspired by the golden 1.5-litre Formula 1 era and finished in deep British Racing Green and yellow.

It matches the house style of the rest of the series (macOS AppKit window, native BRG & brass shortcut bar, keyboard & controller support with rumble), with **no Classic BBC mode** and **zero Acornsoft files or downloads**:

- **Pure floating-point 1965 Grand Prix physics** (120 Hz fixed substep, **zero aerodynamic downforce**, slim monocoque quadratic drag, period bias-ply progressive four-wheel drift, longitudinal load transfer, clutch slip & stall, and stalled-car clip protection).
- **Period-correct 1.5-litre V8** (4-valve 90° flat-plane layout, ~212 bhp @ 10,300 rpm, ~161 Nm @ 8,900 rpm, ~158 mph top speed).
- **Procedural V8 exhaust audio** (`V8PulseEngine`): eight cylinders firing into un-silenced open megaphone pipes with overrun crackle, starter motor, and stereo Doppler-shifted rival V8s.
- **Four clean-room British historic circuits** — generated independently from OpenStreetMap data (**© OpenStreetMap contributors, ODbL**) and stored as self-contained real-metric JSON (`Silverstone 65`, `Brands Hatch 64`, `Oulton Park 63`, `Snetterton 63`).
- **20-car fictional 1965 grid** across six period-inspired team liveries, **each with its own balanced performance profile** (straight-line speed vs cornering agility vs braking confidence — different character, not strictly faster overall).
- **Real-time Apple Metal 3D PBR renderer** (`MTKView`): Cook-Torrance microfacet lighting with clearcoat lacquer, 2048×2048 PCF soft shadows, **per-circuit unique sunlight, sky, cloud, haze, fence, tree, and grandstand/pit-garage themes**, continuous rolling countryside heightfield terrain (grounded hills, trees, and stands), procedural asphalt aggregate and rubber grooves, solid further-back catch fences (`15 m`), solid multi-species trees (`≥ 12.2 m` off-track), ACES tone mapping, freely resizable widescreen window, and live orbiting showroom menus.
- **Authentic 1965 cockpit & live bullet mirrors:** Low reclined bathtub viewpoint, enclosed deep British Racing Green monocoque side coamings with riveted alloy inner walls, watertight sculpted forward cowl, swept-back translucent Perspex wrap-around windscreen, **sculpted spun-chrome bullet mirrors with live `384×384` rear-view reflections**, oxblood leather 3-spoke steering wheel in front of the curved crackle-black dash, front-and-centre tachometer rotated so the **10,200 rpm** redline points straight up at **12 o'clock**, speedometer, ivory gear badge, Dymo-labelled lamps/toggles (`OIL`, `IGN`, `SHIFT`, `BRK`, `PUMP`), and a **Practice-only skid-icon `GRIP` warning bulb**. The dash and wheel bounce rigidly with the 3D car over kerbs, grass, and impacts.
- **Speed-adaptive Pure Pursuit Demo Run (`F7`):** Full kinematic braking lookahead, yaw-rate damping, slide throttle feathering, and clean shifting across all four circuits (`0.0%` off-track, `0` crashes in 140 s automated runs).
- **DualSense / Xbox controller rumble:** Overlapping one-shot CoreHaptics pulses for amber/red G-force grip warnings (synced to the `GRIP` skid bulb), rhythmic kerb chatter, grass bumps, and solid fence/tree impacts.
- **Toggleable camera (`V`):** Switch live between low reclined **Cockpit View** and elevated **3D Chase Cam**.
- **PDF User Guide:** Built locally from [docs/guide/F1_GP_65_UserGuide.md](docs/guide/F1_GP_65_UserGuide.md) via `BBCGameKit/Tools/build_guide.py` (included in release DMGs).

---

## Clean-Room Historic Circuits

| Circuit | Length | Width | Visual Theme & Atmosphere | Recommended Setup (FD / BB / ARB) |
|---|---|---|---|---|
| **Silverstone 65** | 4.71 km | 13.7 m | High-summer RAF airfield, brown 3-rail timber fence, brick pit garages | `27 / 25 / 19` |
| **Brands Hatch 64** | 3.90 km | 10.2 m | Golden late-afternoon Kent amphitheatre (`20.8 m` elevation), green MSV rails, dense woodland | `18 / 24 / 21` |
| **Oulton Park 63** | 4.30 km | 9.4 m | Crisp misty morning Cheshire parkland (pre-chicane), white estate railings, red-brick stands | `19 / 23 / 20` |
| **Snetterton 63** | 3.19 km | 10.4 m | Brisk silver-blue Norfolk RAF airfield, concrete/steel perimeter rails, hangar pit bays | `24 / 24 / 19` |

*All four circuit layouts and building positions are generated independently by `tools/build_silverstone65.py` and `tools/build_historic_tracks.py` from OpenStreetMap data (**© OpenStreetMap contributors**, licensed under the [Open Data Commons Open Database License (ODbL)](https://www.openstreetmap.org/copyright)). Unscaled real GPS footprints are preserved (`Brands Hatch 64`: `3.90 km` vs `4.265 km` pre-1976; `Oulton Park 63`: `4.30 km` vs `4.443 km` in 1963).*

---

## Car Setup Guide (The Three Pit Sliders)

A 1965 Formula 1 car has **no wings** and **no ground effect**. Every corner is taken purely on mechanical tyre grip and balance. Before leaving the pits (or press `F4` during a session), you have three mechanical sliders (`1–40`, saved automatically per circuit; press **`R`** to restore the track's recommended baseline):

### 1. Final Drive (`1` SHORT ↔ `40` TALL)

Changes the crown-wheel-and-pinion ratio multiplying all five forward gears.

- **Lower numbers (LEFT, `1–14` — SHORT):** Stronger wheel torque for brisker acceleration out of hairpins and uphill bends, hitting the 10,600 rpm rev limiter earlier on long straights.
- **Standard (`20` — MEDIUM):** Balanced five-speed spread reaching roughly **154 mph** at redline (drag-limited ~158 mph).
- **Higher numbers (RIGHT, `28–40` — TALL):** Longer legs and higher theoretical top speed (up to ~179 mph gearing headroom), with slightly softer punch off slow bends.

### 2. Brake Bias (`1` = 50% Front ↔ `40` = 70% Front)

Splits braking force between the front and rear Dunlop tyres. Under heavy braking, weight dives onto the front axle.

- **Lower numbers (LEFT, `50–56%` front):** More rear bite helps rotate the nose on trail-braking, but too much rear bias makes the tail step out under straight-line braking.
- **Standard (`24` = ~`60%` front / `40%` rear):** Balanced, confident braking for a mid-engined 1.5 L car with 40/60 static weight distribution.
- **Higher numbers (RIGHT, `64–70%` front):** Rock-steady braking from high speed, with mild resistance to turn-in while still on the brake.

### 3. Anti-Roll Balance (`1` LOOSE ↔ `40` UNDERSTEER)

Adjusts the relative roll stiffness and lateral mechanical grip split between front and rear axles.

- **Lower numbers (LEFT, `1–14` — LOOSE / AGILE):** Sharper initial turn-in and eager tail rotation on throttle.
- **Standard (`20` — BALANCED):** Neutral four-wheel drift near the limit.
- **Higher numbers (RIGHT, `28–40` — STABLE / UNDERSTEER):** Plants the rear tyres on power exits and over crests.

---

## Controls

| Action | Keyboard | Controller (PS5 DualSense / Xbox) |
|---|---|---|
| Throttle | `S` or `↑` | `R2` / `RT` |
| Brake | `A` or `↓` | `L2` / `LT` |
| Steer | `L` `;` or `←` `→` (hold `Space` for full lock) | Left stick |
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

In **The Pits**, use `↑` / `↓` to pick a slider, `←` / `→` to adjust (`⇧` for steps of 5), **`R`** for the circuit's recommended baseline, and `Space` / `Return` to head out onto the track.

---

## Building & Testing

All build artefacts live outside the repository in `~/Developer/Builds/F1_GP_65/` (override with `F1GP65_BUILD_DIR`). Building from source requires the sibling `../BBCGameKit` package.

```zsh
./run_tests.sh          # swift test -c release (20 tests: physics, 4 tracks, mirrors/setup, V8 audio, 140s demo runs)
./bundle_app.sh         # builds and ad hoc signs "F1 GP 65.app"
open "~/Developer/Builds/F1_GP_65/F1 GP 65.app"
```

---

## Licence & Attribution

- **Source code:** [MIT License](LICENSE) — © 2026–2027 Mark Bright.
- **Track data:** Derived independently from OpenStreetMap (**© OpenStreetMap contributors**), licensed under the [Open Data Commons Open Database License (ODbL)](https://www.openstreetmap.org/copyright).

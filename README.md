# F1 GP 65

A standalone, **Hi-Res-only** mid-1960s Formula 1 simulator for macOS, inspired by the 1.5-litre Grand Prix era and built around the **1965 Lotus 33** (*Caledonia 33 Climax V8* in British Racing Green and yellow).

It uses [BBC_Revs](https://github.com/Redbreva/BBC_Revs) as its structural starting point and matches the house style of the rest of the series (macOS AppKit window, `BBCGameKit` F1–F12 strip, keyboard & controller support with rumble), but drops Classic BBC mode and the 6502 engine entirely in favour of:

- **Pure floating-point 1965 Lotus 33 physics** (120 Hz fixed substep, **zero aerodynamic downforce**, slim monocoque quadratic drag, Dunlop R6 bias-ply progressive four-wheel drift, longitudinal load transfer, clutch slip & stall).
- **Coventry Climax FWMV Mk VI** 1.5-litre 4-valve 90° flat-plane V8 (~212 bhp @ 10,300 rpm, ~161 Nm @ 8,900 rpm, ~158 mph top speed).
- **Procedural V8 exhaust audio** (`V8PulseEngine`): eight cylinders firing into un-silenced open megaphone pipes with overrun crackle, starter motor, and stereo Doppler-shifted rival V8s.
- **Five British circuits (four Revs-era + clean-room `Silverstone 65`)** — stored as self-contained real-metric JSON (`Silverstone`, `Silverstone 65`, `Brands Hatch`, `Oulton Park`, `Snetterton`). Zero Acornsoft files or first-run downloads required.
- **20-car fictional 1965 grid** across six period team liveries.
- **Real-time Apple Metal 3D PBR renderer** (`MTKView`): Cook-Torrance microfacet lighting with clearcoat lacquer, 2048×2048 PCF soft directional shadows, Rayleigh/Mie golden-hour sky dome with layered clouds, procedural asphalt aggregate and rubber racing grooves, aerial perspective haze, ACES tone mapping, live rotating/steering 3D front wheels, solid further-back 3-rail catch fence (`15 m`), solid realistic British oaks/elms and Scots pines (`≥ 12.2 m` off-track), grandstands, 1965 open-bay brick pit garages, hay bales, period hoardings, starting gantry, and live 3D showroom menus.
- **Authentic Lotus 33 cockpit & binnacle:** Low reclined bathtub viewpoint, enclosed British Racing Green monocoque side coamings with riveted alloy inner walls, curved translucent Perspex wrap-around windscreen, bolted chrome bullet mirrors, oxblood leather 3-spoke steering wheel in front of the curved crackle-black dash, front-and-centre Smiths tachometer rotated so the **10,200 rpm** redline points straight up at **12 o'clock**, Smiths speedometer, ivory gear badge, Dymo-labelled lamps/toggles (`OIL`, `IGN`, `SHIFT`, `BRK`, `PUMP`), and a **Practice-only skid-icon `GRIP` warning bulb**. The dash and wheel bounce rigidly with the 3D car over kerbs, grass, and impacts.
- **DualSense / Xbox controller rumble:** Overlapping one-shot CoreHaptics pulses for amber/red G-force grip warnings (synced to the `GRIP` skid bulb), rhythmic kerb chatter, grass bumps, and solid fence/tree impacts.
- **Toggleable camera (`V`):** Switch live between low reclined **Cockpit View** and elevated **3D Chase Cam**.
- **PDF User Guide:** See [F1_GP_65_UserGuide.pdf](F1_GP_65_UserGuide.pdf) (built from `docs/guide/F1_GP_65_UserGuide.md`).

---

## Period-Accurate Circuits

| Circuit | Length | 1.5 L F1 History | Recommended Setup (FD / BB / ARB) |
|---|---|---|---|
| **Silverstone** | 4.73 km | Classic Revs layout for comparison | `27 / 25 / 19` |
| **Silverstone 65** | 4.71 km | Clean-room 1965 RAF perimeter (OSM ODbL), 18 grandstands & 4 pit garages | `27 / 25 / 19` |
| **Brands Hatch** | 4.21 km | 1964 British GP (Lotus 25 pole `1:38.1` in 1964) | `18 / 24 / 21` |
| **Oulton Park** | 3.77 km | 1963 International Gold Cup (won by Lotus 25) | `19 / 23 / 20` |
| **Snetterton** | 3.16 km | 1963 Lombank Trophy | `24 / 24 / 19` |

*(`Silverstone 65` is generated independently by `tools/build_silverstone65.py` from OpenStreetMap data © OpenStreetMap contributors, ODbL. The 1984 Nürburgring GP-Strecke and post-1977 Donington Park from Revs are deliberately excluded.)*

---

## Car Setup Guide (The Three Pit Sliders)

A 1965 Formula 1 car has **no wings** and **no ground effect**. Every corner is taken purely on mechanical tyre grip and balance. Before leaving the pits (or press `F4` during a session), you have three mechanical sliders (`1–40`, saved automatically per circuit; press **`R`** to restore the track's recommended baseline):

### 1. Final Drive (`1` SHORT ↔ `40` TALL)

Changes the crown-wheel-and-pinion ratio multiplying all five forward gears.

- **Lower numbers (LEFT, e.g. `1–14` — SHORT):** Stronger wheel torque for brisker acceleration out of hairpins and uphill bends, at the cost of hitting the 10,600 rpm rev limiter earlier on long straights. Best for tight, twisting circuits.
- **Standard (`20` — MEDIUM):** Balanced five-speed spread reaching roughly **154 mph** at redline (drag-limited ~158 mph).
- **Higher numbers (RIGHT, e.g. `28–40` — TALL):** Longer legs and higher theoretical top speed (up to ~179 mph gearing headroom), keeping the engine singing in fourth and fifth along fast straights with slightly softer punch off slow bends.

**How to dial it in:**
- Drive the fastest straight on the circuit in 5th gear.
- If you bounce off **10,300–10,600 rpm** well before the braking point, move the slider **RIGHT** (`+2` to `+4`).
- If you never get past ~**9,200 rpm** at the end of the straight, move the slider **LEFT** (`-2` to `-4`) for stronger exit acceleration.

### 2. Brake Bias (`1` = 50% Front ↔ `40` = 70% Front)

Sets how total braking force is split between the front and rear Dunlop tyres. Under heavy braking, weight pitches forward onto the front axle, so the fronts can normally absorb more load than the rears.

- **Lower numbers (LEFT, `50–56%` front):** Sends more braking work to the rear. Helps the nose pivot eagerly into tight corners (trail-braking rotation), but too much rear bias makes the tail step out under straight-line braking.
- **Standard (`24` = ~`60%` front / `40%` rear):** Balanced, confident braking for a mid-engined 1.5 L car with 40/60 static weight distribution.
- **Higher numbers (RIGHT, `64–70%` front):** Rock-steady braking from high speed into fast corners (such as Stowe or Paddock Hill Bend), with mild resistance to turn-in while still on the pedal. Too much front bias lengthens stopping distances and pushes the nose wide.

**How to dial it in:**
- If the rear **snaps sideways when you brake in a straight line**, nudge Brake Bias **RIGHT** (`+2` to `+3`).
- If the car **refuses to turn in while trail-braking** and feels sluggish stopping, nudge Brake Bias **LEFT** (`-2` to `-3`).

### 3. Anti-Roll Balance (`1` LOOSE ↔ `40` UNDERSTEER)

Adjusts the relative roll stiffness (and therefore lateral mechanical grip split) between the front and rear axles. Because the Lotus 33 rides on narrow cross-ply tyres with a progressive breakaway, this slider sets how naturally the car rotates into a four-wheel drift.

- **Lower numbers (LEFT, `1–14` — LOOSE / AGILE):** Softer front / stiffer rear roll balance. Sharper initial turn-in and eager tail rotation — rewarding if you love balancing the car on the throttle through fast sweepers, but demands quicker counter-steering.
- **Standard (`20` — BALANCED):** Neutral four-wheel drift near the limit; slight lift-off rotation, clean throttle balance.
- **Higher numbers (RIGHT, `28–40` — STABLE / UNDERSTEER):** Stiffer front / softer rear roll balance. Plants the rear tyres firmly on power exits and over crests (like Paddock Hill Bend or Lodge), trading a little mid-corner bite for calm predictability.

**How to dial it in:**
- If you constantly **fight rear slides on corner exit**, move Anti-Roll Balance **RIGHT** (`+2` to `+4`).
- If the front tyres **scrub wide past every apex** even at sensible entry speed, move Anti-Roll Balance **LEFT** (`-2` to `-4`).

### Quick Circuit Recipes

| Circuit | Priority | Suggested Approach |
|---|---|---|
| **Silverstone** | Long straights, sweeping high-speed bends | Slightly **tall Final Drive (`27`)**, steady **Brake Bias (`25`)** for Stowe, slightly **agile Anti-Roll (`19`)** to carry drift speed through Copse and Woodcote. |
| **Brands Hatch** | Elevation plunges & tight Druids hairpin | **Shorter Final Drive (`18`)** for uphill pull out of Druids, balanced **Brake Bias (`24`)**, slightly **calmer Anti-Roll (`21`)** for stability over crests. |
| **Oulton Park** | Fast parkland undulations & Lodge braking | **Short-medium Final Drive (`19`)**, slightly **rearward Brake Bias (`23`)** to rotate into Shell Oils & Lodge, neutral **Anti-Roll (`20`)**. |
| **Snetterton** | Long back straight + heavy braking into Esses | Slightly **tall Final Drive (`24`)**, steady **Brake Bias (`24`)** from top speed, slightly **agile Anti-Roll (`19`)** for Coram. |

---

## Controls

| Action | Keyboard | Controller |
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

All build artefacts live outside the repository in `~/Developer/Builds/F1_GP_65/` (override with `F1GP65_BUILD_DIR`).

```zsh
./run_tests.sh          # swift test -c release (physics, tracks, setup, V8 audio, auto-driver)
./bundle_app.sh         # builds and ad hoc signs "F1 GP 65.app"
open "~/Developer/Builds/F1_GP_65/F1 GP 65.app"
```

To regenerate the Blender 3D artwork (requires Blender 4.x/5.x):

```zsh
/Applications/Blender.app/Contents/MacOS/Blender --background --python tools/render_lotus33.py
```

To render verification PNG snapshots of every screen without opening a window:

```zsh
"~/Developer/Builds/F1_GP_65/F1 GP 65.app/Contents/MacOS/F1GP65App" --snapshot /tmp/f1gp65_snaps
```

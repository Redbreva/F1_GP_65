/* F1 GP 65 — Browser Game Loop, Smiths Dashboard, Gamepad & UI Controller */
(() => {
  'use strict';

  const C = window.F1Core;
  const canvasGL = document.getElementById('gl-canvas');
  const canvasHUD = document.getElementById('hud-canvas');
  const hudCtx = canvasHUD.getContext('2d');
  const renderer = new window.F1Renderer(canvasGL);
  const audio = new C.V8AudioEngine();

  // ---- Build Track objects once ----
  const tracks = {};
  for (const tid of C.TRACK_ORDER) {
    const td = new C.TrackData(window.F1_TRACKS[tid]);
    tracks[tid] = { data: td, line: C.buildRacingLine(td) };
  }

  // ---- Simulation State ----
  const sim = {
    screen: 'title',       // title | tracks | pits | grid | racing | results
    trackId: 'Silverstone65',
    track: tracks.Silverstone65.data,
    racingLine: tracks.Silverstone65.line,
    setup: C.CarSetup.load('Silverstone65', tracks.Silverstone65.data.recommendedSetup),
    raceClassIdx: 1,
    phase: 'practice',     // practice | qualifying | startingLights | race | finished
    demoActive: false,
    paused: false,
    lineMode: 1,           // 0 off, 1 conservative, 2 optimised
    showMap: true,
    cleanHUD: false,
    soundOn: true,
    cameraMode: 0,         // 0 cockpit, 1 chase
    joystickMode: false,
    hasController: false,
    grid: C.makeGrid('A. FRASER'),
    player: C.placeCar(tracks.Silverstone65.data, 0, 0),
    rivals: [],
    lightsElapsed: 0,
    qualRemaining: 180,
    raceLaps: 5,
    lap: 1,
    lapStartT: 0,
    totalT: 0,
    bestLap: null,
    passedHalfway: false,
    bannerMsg: '',
    bannerTimer: 0,
    rngBox: { v: 0x51a7c3d1 },
    wheelSpin: 0,
    pitSliderIndex: 0,
    _chassisBump: { x: 0, y: 0 },
    _fovY: 0.68,
    gridOrder: [],
    results: [],
  };

  function setBanner(msg, dur = 2.6) { sim.bannerMsg = msg; sim.bannerTimer = dur; }

  function loadTrack(id) {
    sim.trackId = id;
    sim.track = tracks[id].data;
    sim.racingLine = tracks[id].line;
    sim.setup = C.CarSetup.load(id, sim.track.recommendedSetup);
    syncPitsUI();
    renderTrackCards();
  }

  function spawnRivals(forQualifying = false) {
    const cls = C.RACE_CLASSES[sim.raceClassIdx];
    sim.rivals = [];
    for (let i = 1; i < sim.grid.length; i++) {
      const prof = sim.grid[i];
      const segOff = forQualifying ? -(i * 22) : -(Math.floor(i / 2) * 2 + 2);
      const lat = (i % 2 === 0 ? -1 : 1) * Math.min(2.6, sim.track.halfWidth * 0.42);
      const idx = sim.track.wrapIndex(segOff);
      const samp = sim.track.sample(idx, 0);
      sim.rivals.push({
        profile: prof,
        x: samp.x + samp.rx * lat, y: samp.y, z: samp.z + samp.rz * lat,
        yaw: Math.atan2(samp.tx, samp.tz),
        seg: idx, lat, speed: forQualifying ? 36 : 0,
        lap: 1, lapT: 0, passedHalfway: false, bestLap: null, totalT: 0,
        progress: -idx * 0.0001,
        paceScale: cls.aiPaceScale * prof.skill,
        finished: false, finishTime: null,
      });
    }
  }

  function updateRivals(dt, racing) {
    const tr = sim.track;
    for (const r of sim.rivals) {
      if (r.finished) continue;
      const liv = r.profile.livery;
      const p = tr.points[r.seg];
      const curv = Math.abs(p.curvature);
      const baseSpd = Math.min(68.0, p.aiSpeed * r.paceScale * (curv > 0.008 ? liv.cornerScale : liv.straightScale));
      const targetSpd = racing ? baseSpd : 0;
      const accel = targetSpd > r.speed ? 6.2 * liv.accelScale : 11.5 * liv.brakeScale;
      r.speed += Math.sign(targetSpd - r.speed) * Math.min(Math.abs(targetSpd - r.speed), accel * dt);

      const moveDist = r.speed * dt;
      let seg = r.seg, rem = moveDist;
      const prevSeg = seg;
      while (rem > 0) {
        const ds = Math.max(0.5, tr.points[seg].ds);
        if (rem >= ds) { rem -= ds; seg = tr.wrapIndex(seg + 1); }
        else break;
      }
      r.seg = seg;
      const samp = tr.sample(seg, Math.min(0.99, rem / Math.max(0.5, tr.points[seg].ds)));
      const targetLat = Math.max(-(tr.halfWidth - 1.5), Math.min(tr.halfWidth - 1.5, p.curvature * 140));
      r.lat += (targetLat - r.lat) * Math.min(1, dt * 1.4);
      r.x = samp.x + samp.rx * r.lat; r.y = samp.y; r.z = samp.z + samp.rz * r.lat;
      r.yaw = Math.atan2(samp.tx, samp.tz);

      if (racing) {
        r.lapT += dt; r.totalT += dt;
        const frac = seg / tr.count;
        if (frac > 0.35 && frac < 0.70) r.passedHalfway = true;
        if (prevSeg > tr.count * 0.80 && seg < tr.count * 0.20) {
          if (r.passedHalfway && r.lapT >= Math.max(25, tr.estimatedLapSeconds * 0.65)) {
            if (r.bestLap === null || r.lapT < r.bestLap) r.bestLap = r.lapT;
            r.lap++;
            if (sim.phase === 'race' && r.lap > sim.raceLaps) { r.finished = true; r.finishTime = r.totalT; }
          }
          r.lapT = 0; r.passedHalfway = false;
        }
        r.progress = (r.lap - 1) + frac;

        // Gentle bumper clip against player
        const dx = sim.player.x - r.x, dz = sim.player.z - r.z;
        const d2 = dx * dx + dz * dz;
        if (d2 < 3.4 && d2 > 0.01) {
          const d = Math.sqrt(d2), nx = dx / d, nz = dz / d;
          const push = (1.85 - d) * 0.55;
          sim.player.x += nx * push; sim.player.z += nz * push;
          const clipScale = (!sim.player.engineRunning && Math.abs(sim.player.vz) < 1.5) ? 0.15 : 1.0;
          const cy = Math.cos(sim.player.yaw), sy = Math.sin(sim.player.yaw);
          sim.player.vx += (cy * nx - sy * nz) * 2.2 * clipScale;
          sim.player.vz += (sy * nx + cy * nz) * 2.2 * clipScale;
          sim.player.impactForce = Math.max(sim.player.impactForce, 0.38);
          audio.crashPulse = Math.max(audio.crashPulse, 0.35);
        }
      }
    }
  }

  function showScreen(name) {
    sim.screen = name;
    ['title', 'tracks', 'pits', 'grid', 'results'].forEach(id => {
      document.getElementById(`screen-${id}`).hidden = (id !== name);
    });
    if (name === 'pits') syncPitsUI();
    if (name === 'tracks') renderTrackCards();
    if (name === 'grid') renderGrid();
    if (name === 'results') renderResults();
    renderShortcutBar();
  }

  function startPractice(demo = false) {
    audio.unlock();
    sim.demoActive = demo;
    sim.paused = false;
    sim.phase = 'practice';
    sim.player = C.placeCar(sim.track, 0, 0);
    sim.rivals = [];
    sim.lap = 1; sim.lapStartT = 0; sim.totalT = 0; sim.bestLap = null; sim.passedHalfway = false;
    if (demo) { sim.player.engineRunning = true; sim.player.rpm = 3800; sim.player.gear = 2; }
    else setBanner('HOLD T TO START · Q FOR 1ST', 3.4);
    showScreen('racing');
  }

  function startQualifying() {
    audio.unlock();
    sim.demoActive = false; sim.paused = false; sim.phase = 'qualifying';
    sim.qualRemaining = 180;
    sim.player = C.placeCar(sim.track, 0, 0);
    sim.lap = 1; sim.lapStartT = 0; sim.totalT = 0; sim.bestLap = null; sim.passedHalfway = false;
    spawnRivals(true);
    // Warm up AI qualifying times cleanly so grid looks authentic even if skipped early
    for (const r of sim.rivals) {
      r.bestLap = null;
    }
    setBanner('QUALIFYING 3:00 · HOLD T TO START', 3.4);
    showScreen('racing');
  }

  function finishQualifying() {
    const est = sim.track.estimatedLapSeconds;
    const cls = C.RACE_CLASSES[sim.raceClassIdx];
    const entries = sim.rivals.map(r => {
      const t = r.bestLap !== null ? r.bestLap : (est / Math.max(0.75, r.paceScale)) * (0.98 + ((r.profile.carNumber * 37) % 100) / 1000);
      return { profile: r.profile, time: t };
    });
    entries.push({ profile: sim.grid[0], time: sim.bestLap });
    entries.sort((a, b) => {
      if (a.time === null && b.time === null) return 0;
      if (a.time === null) return 1;
      if (b.time === null) return -1;
      return a.time - b.time;
    });
    sim.gridOrder = entries;
    showScreen('grid');
  }

  function startRaceFromGrid() {
    audio.unlock();
    sim.demoActive = false; sim.paused = false; sim.phase = 'startingLights';
    sim.lightsElapsed = 0;
    sim.raceLaps = C.RACE_CLASSES[sim.raceClassIdx].laps;
    sim.lap = 1; sim.lapStartT = 0; sim.totalT = 0; sim.bestLap = null; sim.passedHalfway = false;
    const pSlot = sim.gridOrder.length ? Math.max(0, sim.gridOrder.findIndex(e => e.profile.isPlayer)) : 19;
    const pRow = Math.floor(pSlot / 2);
    const pLat = (pSlot % 2 === 0 ? -1 : 1) * Math.min(2.6, sim.track.halfWidth * 0.42);
    sim.player = C.placeCar(sim.track, sim.track.wrapIndex(-(pRow * 2 + 2)), pLat);
    sim.player.engineRunning = true; sim.player.rpm = 2600; sim.player.gear = 1;
    spawnRivals(false);
    setBanner('WATCH THE LIGHTS · Q FOR 1ST ON GREEN', 3.6);
    showScreen('racing');
  }

  function finishRace() {
    const cls = C.RACE_CLASSES[sim.raceClassIdx];
    const list = sim.rivals.map(r => ({
      profile: r.profile,
      progress: r.progress,
      time: r.finishTime !== null ? r.finishTime : (sim.totalT + Math.max(1, (sim.raceLaps - r.progress) * sim.track.estimatedLapSeconds / Math.max(0.75, cls.aiPaceScale))),
    }));
    const pFrac = sim.player.segmentIndex / sim.track.count;
    list.push({ profile: sim.grid[0], progress: (sim.lap - 1) + pFrac, time: sim.totalT });
    list.sort((a, b) => b.progress - a.progress || a.time - b.time);
    sim.results = list;
    sim.phase = 'finished';
    showScreen('results');
  }

  function fmtTime(t) {
    if (t === null || t === undefined) return 'NO TIME';
    const m = Math.floor(t / 60), s = Math.floor(t % 60), d = Math.floor((t * 10) % 10);
    return `${m}:${String(s).padStart(2, '0')}.${d}`;
  }

  // ---- Input: Keyboard + Gamepad API ----
  const keys = new Set();
  let pendingShiftUp = false, pendingShiftDown = false;
  let prevPadButtons = [];

  window.addEventListener('keydown', (e) => {
    const code = e.code;
    if (['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Space'].includes(code) && sim.screen === 'racing') e.preventDefault();
    audio.unlock();
    if (!e.repeat) {
      if (code === 'KeyQ' && sim.screen === 'racing') pendingShiftUp = true;
      if ((code === 'KeyE' || code === 'Tab') && sim.screen === 'racing') { e.preventDefault(); pendingShiftDown = true; }
      if (code === 'KeyP' && sim.screen === 'racing') { sim.paused = !sim.paused; renderShortcutBar(); }
      if (code === 'KeyV' && sim.screen === 'racing') { sim.cameraMode = (sim.cameraMode + 1) % 2; }
      if (code === 'KeyM' && sim.screen === 'racing') { sim.showMap = !sim.showMap; renderShortcutBar(); }
      if (code === 'KeyR') {
        if (sim.screen === 'pits') { sim.setup = sim.track.recommendedSetup.clone(); sim.setup.save(sim.trackId); syncPitsUI(); }
        else if (sim.screen === 'racing' && sim.phase === 'practice') { sim.lineMode = (sim.lineMode + 1) % 3; renderShortcutBar(); }
      }
      if (code === 'Escape' && sim.screen === 'racing') showScreen('pits');
      if (code === 'F3') { sim.soundOn = !sim.soundOn; audio.enabled = sim.soundOn; renderShortcutBar(); }
      if (code === 'F7') startPractice(!sim.demoActive);
      if (code === 'F8' && sim.hasController) { sim.joystickMode = !sim.joystickMode; renderShortcutBar(); }
      if (code === 'F9' && sim.screen === 'racing') {
        if (sim.phase === 'qualifying') finishQualifying();
        else if (sim.phase === 'race') finishRace();
        else showScreen('pits');
      }
      if (code === 'F11') showScreen('tracks');
      if (code === 'F12' && sim.screen === 'racing') { sim.cleanHUD = !sim.cleanHUD; renderShortcutBar(); }
      if ((code === 'Space' || code === 'Enter') && sim.screen !== 'racing') {
        if (sim.screen === 'title') showScreen('pits');
        else if (sim.screen === 'tracks') showScreen('pits');
        else if (sim.screen === 'grid') startRaceFromGrid();
        else if (sim.screen === 'results') showScreen('pits');
      }
    }
    keys.add(code);
  });
  window.addEventListener('keyup', (e) => keys.delete(e.code));
  window.addEventListener('gamepadconnected', () => { sim.hasController = true; sim.joystickMode = true; renderShortcutBar(); });
  window.addEventListener('gamepaddisconnected', () => { sim.hasController = false; sim.joystickMode = false; renderShortcutBar(); });

  function readInput() {
    const inp = { steer: 0, throttle: 0, brake: 0, starter: false, shiftUp: pendingShiftUp, shiftDown: pendingShiftDown, digitalSteer: true, fastSteer: false, casEnabled: false };
    pendingShiftUp = false; pendingShiftDown = false;

    const pads = navigator.getGamepads ? navigator.getGamepads() : [];
    const pad = Array.from(pads || []).find(Boolean);
    if (pad && !sim.hasController) { sim.hasController = true; sim.joystickMode = true; renderShortcutBar(); }

    if (pad && sim.joystickMode) {
      // Exact match to macOS app DualSense/Xbox controller mapping (`main.swift`):
      // Left stick X = steer, R2/L2 = throttle/brake, Triangle/Y = starter,
      // R1/Circle(B) = gear up, L1/Square(X) = gear down, Cross/A = confirm/unpause,
      // D-pad Up = racing line, D-pad Down = map, Options = pause.
      inp.digitalSteer = false;
      inp.steer = pad.axes[0] || 0;
      inp.throttle = (pad.buttons[7] && pad.buttons[7].value) || 0;
      inp.brake = (pad.buttons[6] && pad.buttons[6].value) || 0;
      inp.starter = !!(pad.buttons[3] && pad.buttons[3].pressed) || keys.has('KeyT') || keys.has('KeyY');
      const pressed = (i) => !!(pad.buttons[i] && pad.buttons[i].pressed);
      const edge = (i) => pressed(i) && !prevPadButtons[i];
      if (edge(5) || edge(1)) inp.shiftUp = true;    // R1/RB or Circle/B
      if (edge(4) || edge(2)) inp.shiftDown = true;  // L1/LB or Square/X
      if (edge(9) && !sim.demoActive) { sim.paused = !sim.paused; renderShortcutBar(); }
      if (sim.paused && edge(0)) { sim.paused = false; renderShortcutBar(); }
      if (edge(12) && sim.phase === 'practice') { sim.lineMode = (sim.lineMode + 1) % 3; renderShortcutBar(); } // D-pad Up
      if (edge(13)) { sim.showMap = !sim.showMap; renderShortcutBar(); } // D-pad Down
      prevPadButtons = pad.buttons.map(b => !!b.pressed);
    } else {
      let s = 0;
      if (keys.has('ArrowLeft') || keys.has('KeyA')) s -= 1;
      if (keys.has('ArrowRight') || keys.has('KeyD')) s += 1;
      inp.steer = s;
      inp.throttle = (keys.has('ArrowUp') || keys.has('KeyW')) ? 1 : 0;
      inp.brake = (keys.has('ArrowDown') || keys.has('KeyS')) ? 1 : 0;
      inp.starter = keys.has('KeyT') || keys.has('KeyY');
      inp.fastSteer = keys.has('Space');
    }
    // Keyboard throttle/brake still work even when pad selected
    if (keys.has('ArrowUp') || keys.has('KeyW')) inp.throttle = Math.max(inp.throttle, 1);
    if (keys.has('ArrowDown') || keys.has('KeyS')) inp.brake = Math.max(inp.brake, 1);
    return { inp, pad };
  }

  function triggerRumble(pad, strong, weak, ms) {
    if (!pad || !pad.vibrationActuator || !pad.vibrationActuator.playEffect) return;
    pad.vibrationActuator.playEffect('dual-rumble', { duration: ms, strongMagnitude: Math.min(1, strong), weakMagnitude: Math.min(1, weak) }).catch(() => {});
  }

  // ---- UI Rendering ----
  function renderTrackCards() {
    const grid = document.getElementById('tracks-grid');
    grid.innerHTML = '';
    for (const tid of C.TRACK_ORDER) {
      const td = tracks[tid].data;
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'track-card' + (sim.trackId === tid ? ' selected' : '');
      btn.innerHTML = `
        <div>
          <div class="tc-name">${td.name.toUpperCase()}</div>
          <div class="tc-meta">${(td.lengthMetres/1000).toFixed(2)} km · ${td.roadWidthMetres.toFixed(1)} m wide · Est ${fmtTime(td.estimatedLapSeconds)}</div>
          <div class="tc-note">${td.eraNote}</div>
        </div>
        <canvas width="184" height="136"></canvas>
      `;
      btn.addEventListener('click', () => { loadTrack(tid); });
      btn.addEventListener('dblclick', () => { loadTrack(tid); showScreen('pits'); });
      grid.appendChild(btn);
      drawMiniTrack(btn.querySelector('canvas').getContext('2d'), td, 184, 136, sim.trackId === tid ? '#f0ca54' : '#9cc3a2');
    }
  }

  function drawMiniTrack(ctx, td, w, h, stroke) {
    ctx.clearRect(0, 0, w, h);
    const b = td.bounds;
    const pad = 12;
    const sc = Math.min((w - pad*2) / Math.max(1, b.maxX - b.minX), (h - pad*2) / Math.max(1, b.maxZ - b.minZ));
    const ox = w * 0.5 - ((b.minX + b.maxX) * 0.5) * sc;
    const oy = h * 0.5 + ((b.minZ + b.maxZ) * 0.5) * sc;
    ctx.beginPath();
    td.points.forEach((p, i) => {
      const x = ox + p.x * sc, y = oy - p.z * sc;
      if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
    });
    ctx.closePath();
    ctx.strokeStyle = stroke; ctx.lineWidth = 3.2; ctx.stroke();
    const s0 = td.points[0];
    ctx.fillStyle = '#f0ca54';
    ctx.beginPath(); ctx.arc(ox + s0.x * sc, oy - s0.z * sc, 4, 0, Math.PI * 2); ctx.fill();
  }

  function syncPitsUI() {
    document.getElementById('pits-title').textContent = `THE PITS — ${sim.track.name.toUpperCase()}`;
    const s = sim.setup;
    const vals = [s.finalDrive, s.brakeBias, s.antiRoll];
    document.getElementById('sl-val-0').textContent = `${s.finalDrive}/40 (${s.finalDriveLabel} · ~${s.estimatedTopSpeedMPH} MPH)`;
    document.getElementById('sl-val-1').textContent = `${s.brakeBias}/40 (${s.frontBrakePercent}% F / ${100 - s.frontBrakePercent}% R)`;
    document.getElementById('sl-val-2').textContent = `${s.antiRoll}/40 (${s.antiRollLabel})`;
    vals.forEach((v, i) => {
      const el = document.getElementById(`sl-${i}`);
      el.value = v;
      el.style.setProperty('--progress', `${((v - 1) / 39) * 100}%`);
    });
    document.querySelectorAll('.mode-pill').forEach(b => b.classList.toggle('active', Number(b.dataset.class) === sim.raceClassIdx));
  }

  function rgbCSS(arr) { return `rgb(${arr[0]},${arr[1]},${arr[2]})`; }

  function renderGrid() {
    const cls = C.RACE_CLASSES[sim.raceClassIdx];
    document.getElementById('grid-title').textContent = `STARTING GRID — ${sim.track.name.toUpperCase()}`;
    document.getElementById('grid-sub').textContent = `${cls.name} · ${cls.laps}-LAP GRAND PRIX`;
    const wrap = document.getElementById('grid-rows');
    wrap.innerHTML = '';
    const pole = sim.gridOrder.find(e => e.time !== null)?.time ?? null;
    sim.gridOrder.forEach((e, idx) => {
      const row = document.createElement('div');
      row.className = 'grid-row' + (e.profile.isPlayer ? ' player' : '');
      const gap = (e.time !== null && pole !== null && idx > 0) ? ` (+${(e.time - pole).toFixed(1)})` : '';
      row.innerHTML = `
        <span class="pos">P${idx + 1}</span>
        <span class="swatch"><span style="background:${rgbCSS(e.profile.livery.body)}"></span><span style="background:${rgbCSS(e.profile.livery.stripe)}"></span><span style="background:${rgbCSS(e.profile.livery.body)}"></span></span>
        <span class="drv">#${e.profile.carNumber} ${e.profile.name}</span>
        <span class="team">${e.profile.livery.teamName}</span>
        <span class="time ${idx === 0 ? 'pole' : ''}">${fmtTime(e.time)}${gap}</span>
      `;
      wrap.appendChild(row);
    });
  }

  function renderResults() {
    document.getElementById('results-title').textContent = `FINAL CLASSIFICATION — ${sim.track.name.toUpperCase()}`;
    document.getElementById('results-sub').textContent = `${C.RACE_CLASSES[sim.raceClassIdx].name} · ${sim.raceLaps} LAPS`;
    const wrap = document.getElementById('results-rows');
    wrap.innerHTML = '';
    const win = sim.results[0]?.time ?? 0;
    sim.results.forEach((e, idx) => {
      const row = document.createElement('div');
      row.className = 'grid-row' + (e.profile.isPlayer ? ' player' : '');
      const label = idx === 0 ? fmtTime(e.time) : `+${(e.time - win).toFixed(1)}s`;
      row.innerHTML = `
        <span class="pos">P${idx + 1}</span>
        <span class="swatch"><span style="background:${rgbCSS(e.profile.livery.body)}"></span><span style="background:${rgbCSS(e.profile.livery.stripe)}"></span><span style="background:${rgbCSS(e.profile.livery.body)}"></span></span>
        <span class="drv">#${e.profile.carNumber} ${e.profile.name}</span>
        <span class="team">${e.profile.livery.teamName}</span>
        <span class="time ${idx === 0 ? 'pole' : ''}">${label}</span>
      `;
      wrap.appendChild(row);
    });
  }

  function renderShortcutBar() {
    const onTrack = sim.screen === 'racing';
    const driving = onTrack && !sim.demoActive;
    const inQual = onTrack && sim.phase === 'qualifying';
    const inPractice = onTrack && sim.phase === 'practice';
    const items = [
      { key: onTrack ? 'P' : 'SPC', title: !onTrack ? 'START' : (sim.paused ? 'RESUME' : 'PAUSE'), stat: sim.paused ? 'PAUSED' : '', active: sim.paused, enabled: onTrack ? driving : true, fn: () => onTrack ? (sim.paused = !sim.paused) : showScreen('pits') },
      { key: 'T/Y', title: 'STARTER', stat: sim.player.engineRunning ? 'ON' : 'OFF', active: sim.player.engineRunning, enabled: driving, fn: () => { if (!sim.player.engineRunning) { sim.player.engineRunning = true; sim.player.rpm = 2200; } } },
      { key: 'V', title: 'CAMERA', stat: sim.cameraMode === 0 ? 'DASH' : 'CHASE', active: false, enabled: onTrack, fn: () => { sim.cameraMode = (sim.cameraMode + 1) % 2; } },
      { key: 'R', title: 'LINE', stat: ['OFF','SAFE','FAST'][sim.lineMode], active: sim.lineMode > 0, enabled: inPractice, fn: () => { sim.lineMode = (sim.lineMode + 1) % 3; } },
      { key: 'M', title: 'MAP', stat: sim.showMap ? 'ON' : 'OFF', active: sim.showMap, enabled: onTrack, fn: () => { sim.showMap = !sim.showMap; } },
      { key: 'ESC', title: 'PITS', stat: '', active: false, enabled: onTrack, fn: () => showScreen('pits') },
      { key: 'F12', title: 'CLEAN', stat: sim.cleanHUD ? 'ON' : 'OFF', active: sim.cleanHUD, enabled: onTrack, fn: () => { sim.cleanHUD = !sim.cleanHUD; } },
      { key: 'F7', title: 'DEMO', stat: sim.demoActive ? 'STOP' : 'RUN', active: sim.demoActive, enabled: sim.screen === 'title' || sim.screen === 'tracks' || onTrack, fn: () => startPractice(!sim.demoActive) },
      { key: 'F3', title: 'SOUND', stat: sim.soundOn ? 'ON' : 'OFF', active: sim.soundOn, enabled: true, fn: () => { audio.unlock(); sim.soundOn = !sim.soundOn; audio.enabled = sim.soundOn; } },
      { key: 'F8', title: 'INPUT', stat: sim.joystickMode ? 'PAD' : 'KEYS', active: sim.joystickMode, enabled: sim.hasController, fn: () => { sim.joystickMode = !sim.joystickMode; } },
      { key: 'F9', title: inQual ? 'TO RACE' : 'FINISH', stat: '', active: false, enabled: onTrack, fn: () => inQual ? finishQualifying() : (sim.phase === 'race' ? finishRace() : showScreen('pits')) },
      { key: 'F11', title: 'TRACKS', stat: '', active: false, enabled: sim.screen !== 'tracks', fn: () => showScreen('tracks') },
      { key: 'FS', title: 'FULL', stat: document.fullscreenElement ? 'ON' : '', active: !!document.fullscreenElement, enabled: true, fn: () => {
        if (!document.fullscreenElement) document.documentElement.requestFullscreen?.().catch(() => {});
        else document.exitFullscreen?.().catch(() => {});
      }},
    ];
    const bar = document.getElementById('shortcut-bar');
    bar.innerHTML = '';
    for (const it of items) {
      const b = document.createElement('button');
      b.type = 'button';
      b.className = 'sc-btn' + (it.active && it.enabled ? ' active' : '');
      b.disabled = !it.enabled;
      b.innerHTML = `<span class="sc-key">${it.key}</span><span class="sc-title">${it.title}</span>` + (it.stat ? `<span class="sc-stat">${it.stat}</span>` : '');
      b.addEventListener('click', () => { audio.unlock(); it.fn(); renderShortcutBar(); });
      bar.appendChild(b);
    }
  }

  // ---- Wire Static Buttons ----
  document.getElementById('btn-title-start').addEventListener('click', () => { audio.unlock(); showScreen('pits'); });
  document.getElementById('btn-title-tracks').addEventListener('click', () => { audio.unlock(); showScreen('tracks'); });
  document.getElementById('btn-title-demo').addEventListener('click', () => startPractice(true));
  document.getElementById('btn-tracks-go').addEventListener('click', () => showScreen('pits'));
  document.getElementById('btn-tracks-back').addEventListener('click', () => showScreen('title'));
  document.getElementById('btn-pits-practice').addEventListener('click', () => startPractice(false));
  document.getElementById('btn-pits-qual').addEventListener('click', () => startQualifying());
  document.getElementById('btn-pits-race').addEventListener('click', () => { finishQualifying(); });
  document.getElementById('btn-pits-reset').addEventListener('click', () => { sim.setup = sim.track.recommendedSetup.clone(); sim.setup.save(sim.trackId); syncPitsUI(); });
  document.getElementById('btn-pits-tracks').addEventListener('click', () => showScreen('tracks'));
  document.getElementById('btn-grid-go').addEventListener('click', () => startRaceFromGrid());
  document.getElementById('btn-grid-pits').addEventListener('click', () => showScreen('pits'));
  document.getElementById('btn-res-pits').addEventListener('click', () => showScreen('pits'));
  document.getElementById('btn-res-tracks').addEventListener('click', () => showScreen('tracks'));
  document.querySelectorAll('.mode-pill').forEach(btn => btn.addEventListener('click', () => { sim.raceClassIdx = Number(btn.dataset.class); syncPitsUI(); }));
  [0, 1, 2].forEach(idx => {
    const el = document.getElementById(`sl-${idx}`);
    el.addEventListener('input', () => {
      sim.setup.setIndex(idx, Number(el.value));
      sim.setup.save(sim.trackId);
      syncPitsUI();
    });
  });
  document.addEventListener('fullscreenchange', renderShortcutBar);

  // ---- Crisp 2D Canvas HUD & Smiths Binnacle ----
  function rrect(ctx, x, y, w, h, r) {
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, r);
  }

  function drawTapeTag(ctx, text, cx, y, sc) {
    const tw = Math.max(24 * sc, text.length * 6.0 * sc + 8 * sc);
    const th = 11.5 * sc;
    ctx.save();
    ctx.fillStyle = 'rgba(235, 230, 209, 0.94)';
    ctx.fillRect(cx - tw * 0.5, y, tw, th);
    ctx.strokeStyle = 'rgba(36, 36, 36, 0.82)';
    ctx.lineWidth = 0.85 * sc;
    ctx.strokeRect(cx - tw * 0.5, y, tw, th);
    ctx.fillStyle = '#141414';
    ctx.font = `800 ${Math.max(7, Math.round(7.8 * sc))}px "Helvetica Neue", sans-serif`;
    ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
    ctx.fillText(text, cx, y + th * 0.53);
    ctx.restore();
  }

  function drawSmithsDial(ctx, cx, cy, r, sc, value, maxVal, redStart, label, readout, redlineAtTwelve = false) {
    ctx.save();
    const bz = 3.8 * sc;
    // Outer chrome bezel
    ctx.fillStyle = 'rgba(199, 204, 209, 0.96)';
    ctx.beginPath(); ctx.arc(cx, cy, r + bz, 0, Math.PI * 2); ctx.fill();
    // Deep matte black face
    ctx.fillStyle = 'rgba(15, 18, 20, 0.94)';
    ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI * 2); ctx.fill();

    const sweep = 4.70;
    const redFrac = redStart / maxVal;
    const startA = redlineAtTwelve ? (-sweep * redFrac) : -2.35;
    for (let i = 0; i <= 24; i++) {
      const u = i / 24;
      const a = startA + sweep * u;
      const maj = i % 4 === 0;
      const len = (maj ? 9.5 : 4.8) * sc;
      ctx.strokeStyle = u >= redFrac ? 'rgb(235, 56, 46)' : 'rgb(235, 230, 214)';
      ctx.lineWidth = (maj ? 2.1 : 1.0) * sc;
      ctx.beginPath();
      ctx.moveTo(cx + Math.sin(a) * (r - 3.5 * sc), cy - Math.cos(a) * (r - 3.5 * sc));
      ctx.lineTo(cx + Math.sin(a) * (r - 3.5 * sc - len), cy - Math.cos(a) * (r - 3.5 * sc - len));
      ctx.stroke();
    }
    if (redlineAtTwelve) {
      ctx.fillStyle = 'rgba(245, 61, 46, 0.95)';
      ctx.beginPath();
      ctx.moveTo(cx, cy - r + 12.5 * sc);
      ctx.lineTo(cx - 4.2 * sc, cy - r + 4.5 * sc);
      ctx.lineTo(cx + 4.2 * sc, cy - r + 4.5 * sc);
      ctx.closePath(); ctx.fill();
    }
    ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
    ctx.fillStyle = 'rgba(210, 210, 206, 0.95)';
    ctx.font = `700 ${Math.round(8.8 * sc)}px "Helvetica Neue", sans-serif`;
    ctx.fillText(label, cx, cy + 14.5 * sc);
    ctx.fillStyle = 'rgb(245, 214, 92)';
    ctx.font = `800 ${Math.round(12.8 * sc)}px "Helvetica Neue", sans-serif`;
    ctx.fillText(readout, cx, cy + 28.0 * sc);

    const uVal = Math.max(0, Math.min(1, value / maxVal));
    const ang = startA + sweep * uVal;
    ctx.strokeStyle = 'rgb(245, 107, 36)';
    ctx.lineWidth = 2.8 * sc;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(cx, cy);
    ctx.lineTo(cx + Math.sin(ang) * (r - 9.5 * sc), cy - Math.cos(ang) * (r - 9.5 * sc));
    ctx.stroke();
    ctx.fillStyle = 'rgb(199, 201, 204)';
    ctx.beginPath(); ctx.arc(cx, cy, 4.8 * sc, 0, Math.PI * 2); ctx.fill();
    // Subtle curved glass sheen reflection
    ctx.fillStyle = 'rgba(255, 255, 255, 0.08)';
    ctx.beginPath();
    ctx.ellipse(cx - r * 0.14, cy - r * 0.53, r * 0.575, r * 0.29, 0, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }

  function drawJewelBulb(ctx, cx, cy, r, litCol, haloCol, label, sc) {
    ctx.save();
    if (haloCol) {
      ctx.fillStyle = haloCol;
      ctx.beginPath(); ctx.arc(cx, cy, r * 1.9, 0, Math.PI * 2); ctx.fill();
    }
    ctx.fillStyle = 'rgba(184, 191, 199, 0.95)';
    ctx.beginPath(); ctx.arc(cx, cy, r + 2.2 * sc, 0, Math.PI * 2); ctx.fill();
    ctx.fillStyle = litCol;
    ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI * 2); ctx.fill();
    ctx.fillStyle = 'rgba(255, 255, 255, 0.34)';
    ctx.beginPath(); ctx.ellipse(cx - r * 0.19, cy - r * 0.42, r * 0.36, r * 0.225, 0, 0, Math.PI * 2); ctx.fill();
    ctx.restore();
    if (label) drawTapeTag(ctx, label, cx, cy + r + 4.0 * sc, sc);
  }

  function drawToggleSwitch(ctx, cx, cy, up, label, sc) {
    ctx.save();
    ctx.fillStyle = 'rgba(158, 166, 173, 0.95)';
    ctx.beginPath(); ctx.arc(cx, cy, 6 * sc, 0, Math.PI * 2); ctx.fill();
    ctx.fillStyle = 'rgb(41, 46, 51)';
    ctx.beginPath(); ctx.arc(cx, cy, 3.2 * sc, 0, Math.PI * 2); ctx.fill();
    ctx.strokeStyle = 'rgb(224, 230, 235)';
    ctx.lineWidth = 2.6 * sc; ctx.lineCap = 'round';
    ctx.beginPath(); ctx.moveTo(cx, cy); ctx.lineTo(cx, cy + (up ? -9.5 : 8.5) * sc); ctx.stroke();
    ctx.restore();
    drawTapeTag(ctx, label, cx, cy + 10.5 * sc, sc);
  }

  function drawHUD() {
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = canvasHUD.clientWidth, h = canvasHUD.clientHeight;
    if (canvasHUD.width !== Math.floor(w * dpr) || canvasHUD.height !== Math.floor(h * dpr)) {
      canvasHUD.width = Math.floor(w * dpr);
      canvasHUD.height = Math.floor(h * dpr);
    }
    const ctx = hudCtx;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);
    if (sim.screen !== 'racing' || sim.cleanHUD) return;

    const p = sim.player;
    const isCockpit = sim.cameraMode === 0;

    // Top HUD glass pills (font & mini-map y-offset stay proportionate so zero overlap at any window height!)
    const hs = Math.max(0.78, Math.min(1.0, h / 760));
    const pillH = Math.round(48 * hs);
    const drawPill = (x, y, pw, ph, top, bot) => {
      ctx.save();
      rrect(ctx, x, y, pw, ph, 9);
      ctx.fillStyle = 'rgba(10, 22, 16, 0.72)'; ctx.fill();
      ctx.strokeStyle = 'rgba(240, 202, 84, 0.30)'; ctx.lineWidth = 1.2; ctx.stroke();
      ctx.fillStyle = '#f4f1e4'; ctx.font = `800 ${Math.round(13 * hs)}px "Helvetica Neue", sans-serif`;
      ctx.textAlign = 'left'; ctx.textBaseline = 'top'; ctx.fillText(top, x + 12 * hs, y + 7 * hs);
      ctx.fillStyle = '#c8d6ca'; ctx.font = `700 ${Math.round(12 * hs)}px "Helvetica Neue", sans-serif`;
      ctx.fillText(bot, x + 12 * hs, y + 25 * hs);
      ctx.restore();
    };
    const phaseTop = sim.phase === 'practice' ? 'PRACTICE' : (sim.phase === 'qualifying' ? `QUALY ${fmtTime(Math.max(0, sim.qualRemaining))}` : `RACE · LAP ${sim.lap}/${sim.raceLaps}`);
    const phaseBot = sim.demoActive ? 'DEMO LAP' : fmtTime(sim.totalT - sim.lapStartT);
    const pillGapY = 12 + pillH + 10;
    drawPill(16, 12, 134 * hs, pillH, `LAP ${sim.lap}`, sim.track.shortName);
    drawPill(w * 0.5 - 82 * hs, 12, 164 * hs, pillH, phaseTop, phaseBot);
    drawPill(w - 134 * hs - 16, 12, 134 * hs, pillH, 'BEST', sim.bestLap !== null ? fmtTime(sim.bestLap) : '--:--.-');

    const corner = sim.track.cornerAt(p.trackS);
    if (corner) drawPill(16, pillGapY, 224 * hs, pillH, corner.name.toUpperCase(), `G${corner.gearHint} · ${corner.note}`);

    if (sim.bannerTimer > 0 && sim.bannerMsg) {
      ctx.save();
      ctx.font = `800 ${Math.round(14 * hs)}px "Helvetica Neue", sans-serif`;
      const tw = ctx.measureText(sim.bannerMsg).width + 32;
      rrect(ctx, w * 0.5 - tw * 0.5, pillGapY, tw, Math.round(34 * hs), 8);
      ctx.fillStyle = 'rgba(10, 26, 16, 0.90)'; ctx.fill();
      ctx.strokeStyle = '#f0ca54'; ctx.lineWidth = 1.6; ctx.stroke();
      ctx.fillStyle = '#f0ca54'; ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
      ctx.fillText(sim.bannerMsg, w * 0.5, pillGapY + Math.round(17 * hs));
      ctx.restore();
    }

    if (sim.showMap) {
      const ms = 112 * hs, mw = 134 * hs, mx = w - mw - 16, my = pillGapY;
      ctx.save();
      rrect(ctx, mx, my, mw, ms, 9);
      ctx.fillStyle = 'rgba(10, 22, 16, 0.72)'; ctx.fill();
      ctx.strokeStyle = 'rgba(240, 202, 84, 0.28)'; ctx.lineWidth = 1.2; ctx.stroke();
      const b = sim.track.bounds;
      const sc = Math.min((mw - 18) / Math.max(1, b.maxX - b.minX), (ms - 18) / Math.max(1, b.maxZ - b.minZ));
      const ox = mx + mw * 0.5 - ((b.minX + b.maxX) * 0.5) * sc;
      const oy = my + ms * 0.5 + ((b.minZ + b.maxZ) * 0.5) * sc;
      ctx.beginPath();
      sim.track.points.forEach((pt, i) => {
        const px = ox + pt.x * sc, py = oy - pt.z * sc;
        if (i === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
      });
      ctx.closePath(); ctx.strokeStyle = '#b9cab9'; ctx.lineWidth = 2.0; ctx.stroke();
      for (const r of sim.rivals) {
        ctx.fillStyle = '#e04e38';
        ctx.beginPath(); ctx.arc(ox + r.x * sc, oy - r.z * sc, 2.3, 0, Math.PI * 2); ctx.fill();
      }
      ctx.fillStyle = '#f5d152';
      ctx.beginPath(); ctx.arc(ox + p.x * sc, oy - p.z * sc, 3.6, 0, Math.PI * 2); ctx.fill();
      ctx.restore();
    }

    // Chase Cam corner dials stay on #hud-canvas; Cockpit Smiths binnacle renders via offscreen `dashCanvas`
    // inside WebGL2 so the 3D red-leather wheel ALWAYS turns cleanly IN FRONT of the dials!
    if (!isCockpit) {
      const sc = Math.max(0.82, Math.min(1.16, h / 768.0));
      const mph = Math.abs(p.vz) * 2.23693629;
      drawSmithsDial(ctx, 74 * sc, h - 72 * sc, 46 * sc, sc * 0.90, mph, 180, 155, 'MPH', String(Math.round(mph)), false);
      const tx = w - 76 * sc, tr = 50 * sc;
      drawSmithsDial(ctx, tx, h - 76 * sc, tr, sc * 0.92, p.rpm, 11000, 10200, 'RPM ×1000', p.engineRunning ? (p.rpm / 1000).toFixed(1) : 'OFF', true);
      const gr = 24 * sc, gx = tx - tr - 42 * sc, gy = h - 54 * sc;
      ctx.fillStyle = 'rgba(189,194,199,0.95)'; ctx.beginPath(); ctx.arc(gx, gy, gr + 3 * sc, 0, Math.PI * 2); ctx.fill();
      ctx.fillStyle = 'rgba(240,230,199,0.98)'; ctx.beginPath(); ctx.arc(gx, gy, gr, 0, Math.PI * 2); ctx.fill();
      ctx.fillStyle = '#141414'; ctx.font = `800 ${Math.round(26 * sc)}px "Helvetica Neue", sans-serif`;
      ctx.textAlign = 'center'; ctx.textBaseline = 'middle'; ctx.fillText(C.gearDisplay(p.gear), gx, gy + 1 * sc);
    }
  }

  const dashCanvas = document.createElement('canvas');
  const dashCtx = dashCanvas.getContext('2d');
  function buildDashCanvas() {
    if (sim.screen !== 'racing' || sim.cleanHUD || sim.cameraMode !== 0) return null;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.max(2, canvasHUD.clientWidth), h = Math.max(2, canvasHUD.clientHeight);
    const pw = Math.floor(w * dpr), ph = Math.floor(h * dpr);
    if (dashCanvas.width !== pw || dashCanvas.height !== ph) { dashCanvas.width = pw; dashCanvas.height = ph; }
    const ctx = dashCtx;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    const p = sim.player;
    const tanH = Math.tan(sim._fovY * 0.5);
    const sx = ((sim._chassisBump.x / 0.56) / (2 * tanH)) * h;
    const sy = -((sim._chassisBump.y / 0.56) / (2 * tanH)) * h;
    // Proportionate scale matching the native Metal 3D screenshot at ANY browser height
    const sc = Math.max(0.68, Math.min(1.38, h / 760.0));
    const cx = w * 0.5 + sx;

    ctx.save();
    ctx.translate(0, sy);
    ctx.fillStyle = 'rgb(20, 22, 23)';
    ctx.beginPath();
    ctx.moveTo(cx - 216 * sc, h + 20);
    ctx.lineTo(cx - 208 * sc, h - 98 * sc);
    ctx.quadraticCurveTo(cx - 196 * sc, h - 150 * sc, cx, h - 158 * sc);
    ctx.quadraticCurveTo(cx + 196 * sc, h - 150 * sc, cx + 208 * sc, h - 98 * sc);
    ctx.lineTo(cx + 216 * sc, h + 20);
    ctx.closePath();
    ctx.fill();
    ctx.strokeStyle = 'rgb(64, 96, 68)';
    ctx.lineWidth = 2.4 * sc;
    ctx.stroke();

    const rivets = [
      [cx - 178 * sc, h - 114 * sc], [cx - 116 * sc, h - 134 * sc], [cx - 42 * sc, h - 146 * sc],
      [cx + 42 * sc, h - 146 * sc],  [cx + 116 * sc, h - 134 * sc], [cx + 178 * sc, h - 114 * sc],
    ];
    for (const [rx, ry] of rivets) {
      ctx.fillStyle = 'rgb(184, 189, 194)';
      ctx.beginPath(); ctx.arc(rx, ry, 2.6 * sc, 0, Math.PI * 2); ctx.fill();
      ctx.fillStyle = 'rgba(46, 51, 56, 0.85)';
      ctx.beginPath(); ctx.arc(rx, ry, 0.9 * sc, 0, Math.PI * 2); ctx.fill();
    }

    const tachR = 60 * sc, tachY = h - 76 * sc;
    drawSmithsDial(ctx, cx, tachY, tachR, sc, p.rpm, 11000, 10200, 'RPM ×1000', p.engineRunning ? (p.rpm / 1000).toFixed(1) : 'OFF', true);

    const barW = 74 * sc, barH = 4.5 * sc, barX = cx - barW * 0.5, barY = tachY + tachR + 6 * sc;
    ctx.fillStyle = 'rgba(36, 41, 41, 0.9)'; ctx.fillRect(barX, barY, barW, barH);
    const uRPM = Math.max(0, Math.min(1, p.rpm / 10600));
    ctx.fillStyle = p.rpm >= 10100 ? '#ff3324' : (p.rpm >= 9200 ? '#fac72e' : '#47cc70');
    ctx.fillRect(barX, barY, barW * uRPM, barH);

    const mph = Math.abs(p.vz) * 2.23693629;
    drawSmithsDial(ctx, cx - 126 * sc, h - 55 * sc, 42 * sc, sc, mph, 180, 155, 'MPH', String(Math.round(mph)), false);

    const gr = 26 * sc, gx = cx + 120 * sc, gy = h - 62 * sc;
    ctx.fillStyle = 'rgba(189, 194, 199, 0.95)';
    ctx.beginPath(); ctx.arc(gx, gy, gr + 3.5 * sc, 0, Math.PI * 2); ctx.fill();
    ctx.fillStyle = 'rgba(240, 230, 199, 0.98)';
    ctx.beginPath(); ctx.arc(gx, gy, gr, 0, Math.PI * 2); ctx.fill();
    ctx.strokeStyle = 'rgba(51, 46, 41, 0.95)'; ctx.lineWidth = 2.4 * sc; ctx.stroke();
    ctx.fillStyle = '#141414'; ctx.font = `800 ${Math.round(28 * sc)}px "Helvetica Neue", sans-serif`;
    ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
    ctx.fillText(C.gearDisplay(p.gear), gx, gy + 1 * sc);
    drawTapeTag(ctx, 'GEAR', gx, gy + gr + 5 * sc, sc);

    const shCol = (p.engineRunning && p.rpm >= 10100) ? '#ff291a' : ((p.engineRunning && p.rpm >= 9400) ? '#fabd1f' : 'rgba(56, 26, 23, 0.92)');
    const shHalo = (p.engineRunning && p.rpm >= 10100) ? 'rgba(255,41,26,0.34)' : ((p.engineRunning && p.rpm >= 9400) ? 'rgba(250,189,31,0.28)' : null);
    drawJewelBulb(ctx, cx + 78 * sc, h - 122 * sc, 8.5 * sc, shCol, shHalo, 'SHIFT', sc);

    const oilCol = p.engineRunning ? 'rgba(51, 214, 87, 0.98)' : 'rgba(235, 46, 36, 0.98)';
    const oilHalo = p.engineRunning ? 'rgba(51, 214, 87, 0.22)' : 'rgba(235, 46, 36, 0.28)';
    drawJewelBulb(ctx, cx - 180 * sc, h - 72 * sc, 7.0 * sc, oilCol, oilHalo, 'OIL', sc);
    drawToggleSwitch(ctx, cx - 180 * sc, h - 36 * sc, p.engineRunning, 'IGN', sc);

    const brkOn = p.brakeApplied > 0.15;
    drawJewelBulb(ctx, cx + 178 * sc, h - 72 * sc, 7.0 * sc, brkOn ? '#fa9e1f' : 'rgba(56, 41, 20, 0.92)', brkOn ? 'rgba(250,158,31,0.30)' : null, 'BRK', sc);
    drawToggleSwitch(ctx, cx + 178 * sc, h - 36 * sc, p.engineRunning, 'PUMP', sc);

    if (sim.phase === 'practice') {
      const spdMPH = Math.abs(p.vz) * 2.23693629;
      const gUse = spdMPH > 12 ? Math.max(Math.hypot(p.latG, p.longG * 0.65) / 1.25, Math.max(p.frontSlip, p.rearSlip)) : 0;
      const isRed = gUse >= 0.90, isAmber = !isRed && gUse >= 0.72;
      const kx = cx - 78 * sc, ky = h - 122 * sc, kr = 12 * sc;
      const bg = isRed ? '#f0241a' : (isAmber ? '#f5b31f' : 'rgba(28, 31, 31, 0.94)');
      const ic = isRed ? '#fff' : (isAmber ? '#141414' : 'rgba(112, 117, 112, 0.78)');
      if (isRed || isAmber) {
        ctx.fillStyle = isRed ? 'rgba(255,41,31,0.38)' : 'rgba(250,184,36,0.32)';
        ctx.beginPath(); ctx.arc(kx, ky, kr * 1.85, 0, Math.PI * 2); ctx.fill();
      }
      ctx.fillStyle = 'rgba(189, 194, 199, 0.96)';
      ctx.beginPath(); ctx.arc(kx, ky, kr + 2.2 * sc, 0, Math.PI * 2); ctx.fill();
      ctx.fillStyle = bg;
      ctx.beginPath(); ctx.arc(kx, ky, kr, 0, Math.PI * 2); ctx.fill();
      ctx.fillStyle = ic; ctx.strokeStyle = ic; ctx.lineWidth = 1.6 * sc; ctx.lineCap = 'round';
      rrect(ctx, kx - 6 * sc, ky - 3.6 * sc, 12 * sc, 3.8 * sc, 1.5 * sc); ctx.fill();
      ctx.beginPath(); ctx.moveTo(kx - 4 * sc, ky - 3.4 * sc); ctx.lineTo(kx - 2.5 * sc, ky - 6.8 * sc); ctx.lineTo(kx + 2.5 * sc, ky - 6.8 * sc); ctx.lineTo(kx + 4 * sc, ky - 3.4 * sc); ctx.closePath(); ctx.fill();
      ctx.fillRect(kx - 5.2 * sc, ky - 0.1 * sc, 2.8 * sc, 2.2 * sc);
      ctx.fillRect(kx + 2.4 * sc, ky - 0.1 * sc, 2.8 * sc, 2.2 * sc);
      for (const ox of [-3.8, 3.8]) {
        const bx = kx + ox * sc;
        ctx.beginPath(); ctx.moveTo(bx - 0.8 * sc, ky + 2.6 * sc);
        ctx.bezierCurveTo(bx + 2.0 * sc, ky + 4.4 * sc, bx - 2.8 * sc, ky + 6.2 * sc, bx - 0.6 * sc, ky + 8.0 * sc);
        ctx.stroke();
      }
      ctx.fillStyle = 'rgba(255,255,255,0.22)';
      ctx.beginPath(); ctx.ellipse(kx - kr * 0.1, ky - kr * 0.51, kr * 0.45, kr * 0.21, 0, 0, Math.PI * 2); ctx.fill();
      drawTapeTag(ctx, 'GRIP', kx, ky + kr + 3.5 * sc, sc);
    }
    ctx.restore();
    return dashCanvas;
  }

  // ---- Main Animation Loop (1/120 s fixed physics substep) ----
  let lastT = performance.now() / 1000;
  let accum = 0;
  function frame(ms) {
    const now = ms / 1000;
    const frameDT = Math.min(0.05, Math.max(0.001, now - lastT));
    lastT = now;

    if (sim.screen === 'racing' && !sim.paused) {
      const { inp, pad } = readInput();
      if (sim.bannerTimer > 0) sim.bannerTimer = Math.max(0, sim.bannerTimer - frameDT);
      const sub = 1 / 120;
      accum += frameDT;
      while (accum >= sub) {
        accum -= sub;
        if (sim.phase === 'startingLights') {
          sim.lightsElapsed += sub;
          if (sim.lightsElapsed > 4.25) { sim.phase = 'race'; setBanner('GO! GO! GO!', 1.2); }
        }
        const canDrive = sim.phase !== 'startingLights';
        const stepIn = sim.demoActive
          ? C.computeDemoInput(sim.player, sim.track, sim.racingLine)
          : (canDrive ? inp : { ...inp, throttle: 0, brake: 1, shiftUp: false, shiftDown: false });
        const prevSeg = sim.player.segmentIndex;
        const prevImpact = sim.player.impactForce;
        C.stepPhysics(sim.player, stepIn, sim.setup, sim.track, sub, sim.rngBox);
        if (sim.player.impactForce > prevImpact + 0.15) audio.crashPulse = Math.max(audio.crashPulse, sim.player.impactForce * 0.9);
        inp.shiftUp = false; inp.shiftDown = false;
        sim.wheelSpin += (sim.player.vz / 0.305) * sub;

        if (sim.phase === 'qualifying' || sim.phase === 'race') {
          sim.totalT += sub;
          updateRivals(sub, true);
          if (sim.phase === 'qualifying') {
            sim.qualRemaining -= sub;
            if (sim.qualRemaining <= 0) finishQualifying();
          }
          const frac = sim.player.segmentIndex / sim.track.count;
          if (frac > 0.35 && frac < 0.70) sim.passedHalfway = true;
          if (prevSeg > sim.track.count * 0.80 && sim.player.segmentIndex < sim.track.count * 0.20) {
            const lt = sim.totalT - sim.lapStartT;
            if (sim.passedHalfway && lt >= Math.max(25, sim.track.estimatedLapSeconds * 0.65)) {
              if (sim.bestLap === null || lt < sim.bestLap) sim.bestLap = lt;
              sim.lapStartT = sim.totalT; sim.lap++; sim.passedHalfway = false;
              setBanner(`LAP ${sim.lap} · ${fmtTime(lt)}`, 2.4);
              if (sim.phase === 'race' && sim.lap > sim.raceLaps) finishRace();
            }
          }
        } else if (sim.phase === 'startingLights') {
          updateRivals(sub, false);
        }
      }

      // Audio & rumble update
      audio.active = true;
      audio.enabled = sim.soundOn;
      audio.starterOn = sim.player.starterCranking;
      audio.targetRPM = sim.player.engineRunning ? sim.player.rpm : 0;
      audio.targetThrottle = sim.player.throttleApplied;
      audio.tyreSlip = Math.max(0, Math.max(sim.player.frontSlip, sim.player.rearSlip) - 0.75);
      audio.bump = sim.player.bumpIntensity;

      const gLoad = Math.hypot(sim.player.latG, sim.player.longG);
      if (pad && sim.joystickMode) {
        if (sim.player.impactForce > 0.25) triggerRumble(pad, 0.9, 0.7, 140);
        else if (sim.player.bumpIntensity > 0.22) triggerRumble(pad, sim.player.bumpIntensity * 0.6, sim.player.bumpIntensity * 0.4, 80);
        else if (gLoad > 1.02) triggerRumble(pad, 0.14, 0.24, 70);
      }
    } else {
      audio.active = false;
    }

    renderer.render(sim, now, sim.wheelSpin, buildDashCanvas());
    drawHUD();
    requestAnimationFrame(frame);
  }

  // ---- Boot ----
  renderTrackCards();
  syncPitsUI();
  renderShortcutBar();
  requestAnimationFrame(frame);
})();

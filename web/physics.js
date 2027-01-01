/* F1 GP 65 — Browser Core Physics, Track Data, AI, Liveries & Procedural V8 Audio
 * Faithful JavaScript port of Sources/F1GP65Core/ (MIT License).
 */
(() => {
  'use strict';

  const TRACK_ORDER = ['Silverstone65', 'BrandsHatch64', 'OultonPark63', 'Snetterton63'];

  const TRACK_SHORT = {
    Silverstone65: 'S65',
    BrandsHatch64: 'B64',
    OultonPark63: 'O63',
    Snetterton63: 'S63',
  };

  const LIVERIES = [
    { id: 0, key: 'caledonia', teamName: 'Team Caledonia',      chassisName: 'Caledonia 33 V8',   body: [11, 56, 25],   stripe: [238, 198, 44],  straightScale: 1.000, cornerScale: 1.035, accelScale: 1.000, brakeScale: 1.010 },
    { id: 1, key: 'rossetti',  teamName: 'Scuderia Rossetti',   chassisName: 'Rossetti 158 V8',   body: [188, 28, 24],  stripe: [242, 240, 232], straightScale: 1.045, cornerScale: 0.975, accelScale: 1.030, brakeScale: 0.990 },
    { id: 2, key: 'bourne',    teamName: 'Bourne Motor Racing', chassisName: 'Bourne P261 V8',    body: [14, 48, 38],   stripe: [232, 118, 34],  straightScale: 1.010, cornerScale: 1.000, accelScale: 1.000, brakeScale: 1.040 },
    { id: 3, key: 'surrey',    teamName: 'Surrey Works',        chassisName: 'Surrey T73 V8',     body: [22, 74, 42],   stripe: [240, 240, 236], straightScale: 0.975, cornerScale: 1.020, accelScale: 0.990, brakeScale: 1.030 },
    { id: 4, key: 'austral',   teamName: 'Austral Racing',      chassisName: 'Austral BT11 V8',   body: [16, 56, 32],   stripe: [216, 178, 58],  straightScale: 0.985, cornerScale: 1.030, accelScale: 1.010, brakeScale: 1.000 },
    { id: 5, key: 'belge',     teamName: 'Ecurie Ardenne',      chassisName: 'Ardenne BT11 V8',   body: [28, 52, 122],  stripe: [238, 212, 62],  straightScale: 1.025, cornerScale: 0.970, accelScale: 1.020, brakeScale: 0.980 },
  ];

  const RACE_CLASSES = [
    { id: 0, name: 'NOVICE',       aiPaceScale: 0.87, laps: 3 },
    { id: 1, name: 'AMATEUR',      aiPaceScale: 0.94, laps: 5 },
    { id: 2, name: 'PROFESSIONAL', aiPaceScale: 1.00, laps: 8 },
  ];

  function makeGrid(playerName = 'A. FRASER') {
    const clean = (playerName || 'A. FRASER').trim().toUpperCase() || 'A. FRASER';
    const parts = clean.split(/\s+/);
    const pShort = (parts[parts.length - 1] || clean).slice(0, 3);
    const rivals = [
      ['G. HENDERSON', 'HEN', 2, 2, 1.010],
      ['L. FERRARO',   'FER', 6, 1, 1.000],
      ['D. CALDWELL',  'CAL', 8, 4, 0.995],
      ['H. MCLENNAN',  'MCL', 10, 3, 0.990],
      ['P. MOREAU',    'MOR', 12, 2, 0.985],
      ['E. BELLINI',   'BEL', 14, 1, 0.980],
      ['R. WHITAKER',  'WHI', 16, 0, 0.975],
      ['N. HARGREAVES','HAR', 18, 3, 0.970],
      ['K. LINDQVIST', 'LIN', 20, 4, 0.965],
      ['T. BEAUMONT',  'BEA', 22, 5, 0.960],
      ['F. DELACROIX', 'DEL', 24, 1, 0.955],
      ['B. PEMBERTON', 'PEM', 26, 2, 0.950],
      ['C. ASHWORTH',  'ASH', 28, 3, 0.942],
      ['J. VAN DER BERG', 'VDB', 30, 5, 0.935],
      ['W. KERR',      'KER', 32, 4, 0.928],
      ['M. CONTI',     'CON', 34, 1, 0.920],
      ['O. FINLAY',    'FIN', 36, 5, 0.910],
      ['S. RADCLIFFE', 'RAD', 38, 3, 0.900],
      ['I. MACKAY',    'MAC', 40, 5, 0.890],
    ];
    const list = [{ id: 0, name: clean, shortCode: pShort, carNumber: 4, livery: LIVERIES[0], skill: 1.0, isPlayer: true }];
    rivals.forEach((r, i) => {
      list.push({ id: i + 1, name: r[0], shortCode: r[1], carNumber: r[2], livery: LIVERIES[r[3]], skill: r[4], isPlayer: false });
    });
    return list;
  }

  class CarSetup {
    constructor(finalDrive = 20, brakeBias = 24, antiRoll = 20) {
      this.finalDrive = Math.max(1, Math.min(40, finalDrive | 0));
      this.brakeBias = Math.max(1, Math.min(40, brakeBias | 0));
      this.antiRoll = Math.max(1, Math.min(40, antiRoll | 0));
    }
    clone() { return new CarSetup(this.finalDrive, this.brakeBias, this.antiRoll); }
    get finalDriveRatioMultiplier() { return 1.16 - 0.30 * ((this.finalDrive - 1) / 39.0); }
    get estimatedTopSpeedMPH() { return Math.round(154.0 / this.finalDriveRatioMultiplier); }
    get frontBrakeFraction() { return 0.50 + 0.20 * ((this.brakeBias - 1) / 39.0); }
    get frontBrakePercent() { return Math.round(this.frontBrakeFraction * 100); }
    get antiRollBias() { return ((this.antiRoll - 20.0) / 20.0) * 0.14; }
    get finalDriveLabel() { return this.finalDrive <= 12 ? 'SHORT' : (this.finalDrive <= 27 ? 'MEDIUM' : 'TALL'); }
    get antiRollLabel() {
      if (this.antiRoll <= 12) return 'LOOSE';
      if (this.antiRoll <= 17) return 'AGILE';
      if (this.antiRoll <= 23) return 'BALANCED';
      if (this.antiRoll <= 29) return 'STABLE';
      return 'UNDERSTEER';
    }
    setIndex(i, v) {
      const c = Math.max(1, Math.min(40, v | 0));
      if (i === 0) this.finalDrive = c;
      else if (i === 1) this.brakeBias = c;
      else if (i === 2) this.antiRoll = c;
    }
    save(trackId) {
      try { localStorage.setItem(`F1GP65.setup.${trackId}`, JSON.stringify(this)); } catch (_) {}
    }
    static load(trackId, fallback) {
      try {
        const s = localStorage.getItem(`F1GP65.setup.${trackId}`);
        if (s) {
          const d = JSON.parse(s);
          return new CarSetup(d.finalDrive, d.brakeBias, d.antiRoll);
        }
      } catch (_) {}
      return new CarSetup(fallback.finalDrive, fallback.brakeBias, fallback.antiRoll);
    }
  }

  class TrackData {
    static fenceRunOff = 15.0;
    static minTreeRunOff = 12.2;

    constructor(raw) {
      this.id = raw.id;
      this.name = raw.name;
      this.shortName = TRACK_SHORT[raw.id] || raw.id.slice(0, 3).toUpperCase();
      this.country = raw.country;
      this.event = raw.event;
      this.eraNote = raw.eraNote;
      this.attribution = raw.attribution || 'Geometry & building positions © OpenStreetMap contributors (ODbL).';
      this.recommendedSetup = new CarSetup(raw.recommendedSetup.finalDrive, raw.recommendedSetup.brakeBias, raw.recommendedSetup.antiRoll);
      this.lengthMetres = raw.lengthMetres;
      this.roadWidthMetres = raw.roadWidthMetres;
      this.halfWidth = raw.roadWidthMetres * 0.5;
      this.kerbWidthMetres = raw.kerbWidthMetres;
      this.estimatedLapSeconds = raw.estimatedLapSeconds;
      this.corners = raw.corners || [];

      const rpts = raw.points;
      const n = rpts.length;
      this.points = new Array(n);
      let sAcc = 0;
      let mnX = Infinity, mxX = -Infinity, mnZ = Infinity, mxZ = -Infinity;
      let mnY = Infinity, mxY = -Infinity;
      for (let i = 0; i < n; i++) {
        const cur = rpts[i], prev = rpts[(i - 1 + n) % n], next = rpts[(i + 1) % n];
        const x = cur[0], y = cur[1], z = cur[2];
        const ds = Math.hypot(next[0] - x, next[2] - z);
        const dx = next[0] - prev[0], dz = next[2] - prev[2];
        const len = Math.max(Math.hypot(dx, dz), 1e-6);
        const tx = dx / len, tz = dz / len;
        const rx = tz, rz = -tx;
        this.points[i] = {
          x, y, z, s: sAcc, ds, tx, tz, rx, rz,
          curvature: cur[3], slope: cur[4], aiSpeed: cur[5],
          kerbLeft: cur[6] > 0.5, kerbRight: cur[7] > 0.5,
        };
        sAcc += ds;
        if (x < mnX) mnX = x; if (x > mxX) mxX = x;
        if (z < mnZ) mnZ = z; if (z > mxZ) mxZ = z;
        if (y < mnY) mnY = y; if (y > mxY) mxY = y;
      }
      this.count = n;
      this.totalLength = sAcc;
      this.bounds = { minX: mnX, maxX: mxX, minZ: mnZ, maxZ: mxZ, minY: mnY, maxY: mxY };

      this.stands = (raw.stands || []).map(st => ({ x: st[0], y: st[1], z: st[2], along: st[3], kind: st[4] | 0 }));

      // Single source of truth for rendered & solid trees
      const minClear = this.halfWidth + TrackData.minTreeRunOff;
      const rawTrees = raw.trees || [];
      const step = Math.max(1, Math.floor(rawTrees.length / 440));
      const cleanTrees = [];
      for (let idx = 0; idx < rawTrees.length; idx += step) {
        const t = rawTrees[idx];
        let tx = t[0], ty = t[1], tz = t[2];
        const kind = t[3] | 0, height = t[4];
        let bestI = 0, bestD2 = Infinity;
        for (let k = 0; k < n; k++) {
          const dx = tx - this.points[k].x, dz = tz - this.points[k].z;
          const d2 = dx * dx + dz * dz;
          if (d2 < bestD2) { bestD2 = d2; bestI = k; }
        }
        const d = Math.sqrt(bestD2);
        if (d < minClear) {
          const pt = this.points[bestI];
          const nx = d > 1e-3 ? (tx - pt.x) / d : pt.rx;
          const nz = d > 1e-3 ? (tz - pt.z) / d : pt.rz;
          const push = minClear + ((idx * 17) % 5) * 0.45;
          const candX = pt.x + nx * push, candZ = pt.z + nz * push;
          if (this.stands.some(st => Math.hypot(candX - st.x, candZ - st.z) < 19.0)) continue;
          tx = candX; tz = candZ; ty = pt.y;
        }
        const trunkRadius = Math.max(0.32, Math.min(0.66, height * 0.045));
        cleanTrees.push({ x: tx, y: ty, z: tz, kind, height, trunkRadius });
      }
      this.trees = cleanTrees;
    }

    wrapIndex(i) {
      const n = this.count;
      return ((i % n) + n) % n;
    }

    sample(index, t) {
      const i0 = this.wrapIndex(index);
      const i1 = this.wrapIndex(index + 1);
      const a = this.points[i0], b = this.points[i1];
      const u = Math.max(0, Math.min(1, t));
      const tx = a.tx + (b.tx - a.tx) * u, tz = a.tz + (b.tz - a.tz) * u;
      const tl = Math.max(1e-6, Math.hypot(tx, tz));
      const utx = tx / tl, utz = tz / tl;
      return {
        x: a.x + (b.x - a.x) * u,
        y: a.y + (b.y - a.y) * u,
        z: a.z + (b.z - a.z) * u,
        s: a.s + a.ds * u,
        tx: utx, tz: utz,
        rx: utz, rz: -utx,
        slope: a.slope + (b.slope - a.slope) * u,
      };
    }

    project(x, z, hintIndex) {
      const n = this.count;
      let bestI = this.wrapIndex(hintIndex);
      let bestD2 = Infinity;
      const window = 34;
      for (let off = -window; off <= window; off++) {
        const i = this.wrapIndex(hintIndex + off);
        const p = this.points[i];
        const dx = x - p.x, dz = z - p.z;
        const d2 = dx * dx + dz * dz;
        if (d2 < bestD2) { bestD2 = d2; bestI = i; }
      }
      if (bestD2 > 1600) {
        for (let i = 0; i < n; i++) {
          const p = this.points[i];
          const dx = x - p.x, dz = z - p.z;
          const d2 = dx * dx + dz * dz;
          if (d2 < bestD2) { bestD2 = d2; bestI = i; }
        }
      }
      const p0 = this.points[bestI];
      const p1 = this.points[this.wrapIndex(bestI + 1)];
      const sx = p1.x - p0.x, sz = p1.z - p0.z;
      const sl2 = Math.max(1e-6, sx * sx + sz * sz);
      let t = ((x - p0.x) * sx + (z - p0.z) * sz) / sl2;
      let idx = bestI;
      if (t < 0) {
        idx = this.wrapIndex(bestI - 1);
        const q0 = this.points[idx];
        const qsx = p0.x - q0.x, qsz = p0.z - q0.z;
        t = Math.max(0, Math.min(1, ((x - q0.x) * qsx + (z - q0.z) * qsz) / Math.max(1e-6, qsx * qsx + qsz * qsz)));
      } else {
        t = Math.max(0, Math.min(1, t));
      }
      const samp = this.sample(idx, t);
      const dx = x - samp.x, dz = z - samp.z;
      const latOffset = dx * samp.rx + dz * samp.rz;
      return { index: idx, t, s: samp.s, y: samp.y, latOffset, slope: samp.slope };
    }

    cornerAt(s) {
      const f = ((s / this.totalLength) % 1 + 1) % 1;
      for (const c of this.corners) {
        if (f >= c.fractionStart && f <= c.fractionEnd) return c;
      }
      return null;
    }
  }

  function buildRacingLine(track) {
    function compute(muLat, maxLatFrac, brakeG) {
      const n = track.count;
      const usableHalf = Math.max(1.0, (track.halfWidth - 1.35) * maxLatFrac);
      let lat = new Float64Array(n);
      for (let i = 0; i < n; i++) lat[i] = Math.max(-usableHalf, Math.min(usableHalf, track.points[i].curvature * 230.0));
      for (let pass = 0; pass < 2; pass++) {
        const next = new Float64Array(n);
        for (let i = 0; i < n; i++) {
          let sum = 0;
          for (let d = -3; d <= 3; d++) sum += lat[track.wrapIndex(i + d)];
          next[i] = sum / 7.0;
        }
        lat = next;
      }
      const xs = new Float64Array(n), ys = new Float64Array(n), zs = new Float64Array(n);
      for (let i = 0; i < n; i++) {
        const p = track.points[i];
        xs[i] = p.x + p.rx * lat[i]; ys[i] = p.y; zs[i] = p.z + p.rz * lat[i];
      }
      const ds = new Float64Array(n), v = new Float64Array(n);
      for (let i = 0; i < n; i++) {
        const i0 = track.wrapIndex(i - 2), i1 = track.wrapIndex(i + 2), n1 = track.wrapIndex(i + 1);
        ds[i] = Math.max(0.5, Math.hypot(xs[n1] - xs[i], zs[n1] - zs[i]));
        const ax = xs[i] - xs[i0], az = zs[i] - zs[i0];
        const bx = xs[i1] - xs[i], bz = zs[i1] - zs[i];
        const la = Math.max(0.1, Math.hypot(ax, az)), lb = Math.max(0.1, Math.hypot(bx, bz));
        const dth = Math.abs(Math.atan2(ax * bz - az * bx, ax * bx + az * bz));
        const k = dth / (0.5 * (la + lb));
        v[i] = k > 0.0005 ? Math.min(71.0, Math.sqrt(muLat * 9.81 / k)) : 71.0;
      }
      for (let pass = 0; pass < 3; pass++) {
        for (let i = n - 1; i >= 0; i--) {
          const in_ = track.wrapIndex(i + 1);
          v[i] = Math.min(v[i], Math.sqrt(v[in_] * v[in_] + 2.0 * brakeG * ds[i]));
        }
      }
      for (let pass = 0; pass < 3; pass++) {
        for (let i = 0; i < n; i++) {
          const in_ = track.wrapIndex(i + 1);
          const aFwd = Math.max(1.4, 7.0 - 0.072 * v[i]);
          v[in_] = Math.min(v[in_], Math.sqrt(v[i] * v[i] + 2.0 * aFwd * ds[i]));
        }
      }
      const out = new Array(n);
      for (let i = 0; i < n; i++) {
        const nextV = v[track.wrapIndex(i + 1)];
        const dv = (nextV - v[i]) / ds[i] * v[i];
        const zone = dv < -3.2 ? 'brake' : (dv < 0.8 && v[i] < 62.0 ? 'lift' : 'throttle');
        out[i] = { x: xs[i], y: ys[i], z: zs[i], latOffset: lat[i], speed: v[i], zone, brakeMarker: false };
      }
      for (let i = 0; i < n; i++) {
        if (out[i].zone === 'brake' && out[track.wrapIndex(i - 1)].zone !== 'brake') out[i].brakeMarker = true;
      }
      return out;
    }
    return {
      conservative: compute(1.15, 0.72, 9.2),
      optimised: compute(1.32, 0.86, 10.6),
    };
  }

  // Exact Lotus 33 / Climax FWMV Mk VI physics constants
  const P = {
    mass: 545.0, gravity: 9.81, wheelbase: 2.31, frontCG: 1.386, rearCG: 0.924,
    cgHeight: 0.29, yawInertia: 540.0, airDensity: 1.225, frontalArea: 0.74,
    dragCoeff: 0.62, rollingResist: 0.014, wheelRadius: 0.305,
    peakMuTarmac: 1.38, peakMuKerb: 1.22, peakMuGrass: 0.42, brakePeakForce: 6400.0,
    maxSteerAngle: 16.5 * Math.PI / 180.0,
    idleRPM: 1400.0, redlineRPM: 10600.0, revCutRPM: 10850.0,
    finalDriveBase: 4.78, gearRatios: [-3.10, 0.0, 2.92, 1.98, 1.48, 1.18, 0.99],
    drivetrainEfficiency: 0.90,
  };

  function engineTorqueNm(rpm) {
    const r = Math.max(0, rpm);
    if (r >= P.revCutRPM) return 0;
    const curve = [
      [0, 45], [1500, 86], [3000, 108], [4500, 126], [6000, 142],
      [7500, 154], [8900, 161], [9800, 156], [10300, 146.5], [10600, 132], [10850, 0],
    ];
    for (let i = 0; i < curve.length - 1; i++) {
      const [r0, t0] = curve[i], [r1, t1] = curve[i + 1];
      if (r <= r1) return t0 + (t1 - t0) * ((r - r0) / Math.max(r1 - r0, 1));
    }
    return 0;
  }

  function shapeSteer(raw) {
    const mag = Math.abs(raw);
    if (mag <= 0.02) return 0;
    const u = Math.min(1, (mag - 0.02) / 0.98);
    const curved = 0.42 * u + 0.58 * u * u;
    return raw < 0 ? -curved : curved;
  }

  function biasPlyLateral(alpha, B) {
    const C = 1.48, E = -0.35;
    const ba = B * alpha;
    return Math.sin(C * Math.atan(ba - E * (ba - Math.atan(ba))));
  }

  function makeCarState() {
    return {
      x: 0, y: 0, z: 0, yaw: 0, vx: 0, vz: 0, yawRate: 0,
      pitch: 0, roll: 0, rideHeight: 0, verticalVel: 0,
      engineRunning: false, starterCranking: false, starterTimer: 0,
      rpm: 0, gear: 1, clutch: 1, shiftTimer: 0,
      throttleApplied: 0, brakeApplied: 0,
      steerWheelAngle: 0, steerInputSmoothed: 0, visualSteerRatio: 0,
      segmentIndex: 0, segmentT: 0, trackS: 0, latOffset: 0, trackSlope: 0,
      onGrassLeft: false, onGrassRight: false, onKerbLeft: false, onKerbRight: false,
      frontSlip: 0, rearSlip: 0, latG: 0, longG: 0, longitudinalAccel: 0,
      bumpIntensity: 0, impactForce: 0, fenceCrashTimer: 0,
    };
  }

  function gearDisplay(gear) { return gear === 0 ? 'R' : (gear === 1 ? 'N' : String(gear - 1)); }

  function placeCar(track, index, latOffset = 0, facingForward = true) {
    const s = makeCarState();
    const samp = track.sample(index, 0);
    s.x = samp.x + samp.rx * latOffset;
    s.y = samp.y;
    s.z = samp.z + samp.rz * latOffset;
    s.yaw = Math.atan2(samp.tx, samp.tz) + (facingForward ? 0 : Math.PI);
    s.segmentIndex = track.wrapIndex(index);
    s.trackS = track.points[s.segmentIndex].s;
    s.latOffset = latOffset;
    s.trackSlope = samp.slope;
    return s;
  }

  function stepPhysics(s, input, setup, track, dt, rngBox) {
    s.impactForce = Math.max(0, s.impactForce - dt * 10.0);

    if (s.fenceCrashTimer > 0) {
      s.fenceCrashTimer = Math.max(0, s.fenceCrashTimer - dt);
      s.vx *= Math.exp(-6.0 * dt);
      s.vz *= Math.exp(-5.0 * dt);
      s.yawRate *= Math.exp(-7.0 * dt);
      s.x += (Math.cos(s.yaw) * s.vx + Math.sin(s.yaw) * s.vz) * dt;
      s.z += (-Math.sin(s.yaw) * s.vx + Math.cos(s.yaw) * s.vz) * dt;
      s.rpm = s.engineRunning ? Math.max(P.idleRPM, s.rpm - 4500 * dt) : 0;
      const proj = track.project(s.x, s.z, s.segmentIndex);
      const hardFence = track.halfWidth + TrackData.fenceRunOff - 0.85;
      if (Math.abs(proj.latOffset) > hardFence) {
        const cl = proj.latOffset > 0 ? hardFence : -hardFence;
        const samp = track.sample(proj.index, proj.t);
        s.x = samp.x + samp.rx * cl; s.z = samp.z + samp.rz * cl;
        s.latOffset = cl; s.vx *= -0.15; s.vz *= 0.45;
      } else s.latOffset = proj.latOffset;
      s.segmentIndex = proj.index; s.segmentT = proj.t; s.trackS = proj.s; s.y = proj.y;
      if (s.fenceCrashTimer === 0) {
        const safeLat = Math.max(-(track.halfWidth - 1.2), Math.min(track.halfWidth - 1.2, proj.latOffset));
        const samp = track.sample(proj.index, proj.t);
        s.x = samp.x + samp.rx * safeLat; s.z = samp.z + samp.rz * safeLat;
        s.yaw = Math.atan2(samp.tx, samp.tz);
        s.vx = 0; s.vz = 0; s.yawRate = 0; s.latOffset = safeLat;
        s.gear = 1; s.shiftTimer = 0; s.clutch = 1;
        s.steerInputSmoothed = 0; s.steerWheelAngle = 0; s.visualSteerRatio = 0;
      }
      return;
    }

    const prevGear = s.gear;
    if (s.shiftTimer > 0) {
      s.shiftTimer = Math.max(0, s.shiftTimer - dt);
      s.clutch = 0;
    } else {
      s.clutch = Math.min(1, s.clutch + dt * 5.0);
    }
    if (input.shiftUp && s.gear < 6 && s.shiftTimer <= 0.02) { s.gear++; s.shiftTimer = 0.14; s.clutch = 0; }
    if (input.shiftDown && s.gear > 0 && s.shiftTimer <= 0.02) { s.gear--; s.shiftTimer = 0.14; s.clutch = 0; }
    if (s.gear !== prevGear && s.gear <= 2 && prevGear <= 2 && s.engineRunning) s.rpm = Math.max(s.rpm, P.idleRPM + 400);

    const thT = Math.max(0, Math.min(1, input.throttle));
    const brT = Math.max(0, Math.min(1, input.brake));
    s.throttleApplied += (thT - s.throttleApplied) * Math.min(1, dt * 18.0);
    s.brakeApplied += (brT - s.brakeApplied) * Math.min(1, dt * 16.0);

    const rawSteer = Math.max(-1, Math.min(1, input.steer));
    if (input.digitalSteer) {
      if (Math.abs(rawSteer) < 0.01) {
        s.steerInputSmoothed *= Math.exp(-7.5 * dt);
        if (Math.abs(s.steerInputSmoothed) < 0.005) s.steerInputSmoothed = 0;
      } else {
        const ramp = input.fastSteer ? 5.2 : 3.2;
        const step = rawSteer > s.steerInputSmoothed ? ramp * dt : -ramp * dt;
        const next = s.steerInputSmoothed + step;
        s.steerInputSmoothed = ((rawSteer > s.steerInputSmoothed && next >= rawSteer) || (rawSteer < s.steerInputSmoothed && next <= rawSteer)) ? rawSteer : next;
      }
    } else {
      const shaped = shapeSteer(rawSteer);
      s.steerInputSmoothed += (shaped - s.steerInputSmoothed) * Math.min(1, dt * 16.0);
    }
    const shapedForLock = input.digitalSteer ? (s.steerInputSmoothed * (0.45 + 0.55 * Math.abs(s.steerInputSmoothed))) : s.steerInputSmoothed;
    const vSteer = Math.max(7.0, Math.abs(s.vz));
    const speedLock = Math.min(P.maxSteerAngle, Math.atan(P.wheelbase * 1.70 * P.gravity / (vSteer * vSteer)) + 0.042);
    const revScale = s.gear === 0 ? 0.58 : 1.0;
    s.steerWheelAngle += (shapedForLock * speedLock * revScale - s.steerWheelAngle) * Math.min(1, dt * 18.0);
    s.visualSteerRatio = s.steerInputSmoothed;

    if (!s.engineRunning) {
      s.starterCranking = !!input.starter;
      if (input.starter) {
        s.starterTimer += dt;
        s.rpm = 380 + 80 * Math.sin(s.starterTimer * 28.0);
        if (s.starterTimer > 0.65) { s.engineRunning = true; s.starterCranking = false; s.starterTimer = 0; s.rpm = P.idleRPM + 900; }
      } else {
        s.starterTimer = Math.max(0, s.starterTimer - dt * 2.0);
        s.rpm = Math.max(0, s.rpm - 1800 * dt);
      }
    } else s.starterCranking = false;

    const halfCar = 0.72;
    const leftEdge = s.latOffset - halfCar, rightEdge = s.latOffset + halfCar;
    s.onGrassLeft = leftEdge < -track.halfWidth;
    s.onGrassRight = rightEdge > track.halfWidth;
    const segPt = track.points[s.segmentIndex];
    s.onKerbLeft = segPt.kerbLeft && leftEdge < -(track.halfWidth - track.kerbWidthMetres) && !s.onGrassLeft;
    s.onKerbRight = segPt.kerbRight && rightEdge > (track.halfWidth - track.kerbWidthMetres) && !s.onGrassRight;

    const surfMu = (g, k) => g ? P.peakMuGrass : (k ? P.peakMuKerb : P.peakMuTarmac);
    const muBase = 0.5 * (surfMu(s.onGrassLeft, s.onKerbLeft) + surfMu(s.onGrassRight, s.onKerbRight));

    const totalWeight = P.mass * P.gravity;
    const loadTransfer = Math.max(-totalWeight * 0.28, Math.min(totalWeight * 0.28, P.mass * s.longitudinalAccel * P.cgHeight / P.wheelbase));
    const fzFront = Math.max(totalWeight * 0.14, totalWeight * (P.rearCG / P.wheelbase) - loadTransfer);
    const fzRear = Math.max(totalWeight * 0.14, totalWeight * (P.frontCG / P.wheelbase) + loadTransfer);

    const arb = setup.antiRollBias;
    const muFrontLat = muBase * 0.95 * (1.0 - arb);
    const muRearLat = muBase * 1.11 * (1.0 + arb);

    const ratio = P.gearRatios[s.gear];
    const totalRatio = ratio * P.finalDriveBase * setup.finalDriveRatioMultiplier;
    const isEngaged = s.engineRunning && s.gear !== 1 && s.shiftTimer <= 0;
    let driveForceRear = 0;

    if (s.engineRunning) {
      if (!isEngaged) {
        const targetRPM = s.throttleApplied > 0.05 ? P.idleRPM + (P.redlineRPM - P.idleRPM) * Math.pow(s.throttleApplied, 0.85) : P.idleRPM;
        s.rpm += (targetRPM - s.rpm) * Math.min(1, dt * (targetRPM > s.rpm ? 7.5 : 3.6));
        s.rpm = Math.min(P.revCutRPM, Math.max(P.idleRPM * 0.9, s.rpm));
      } else {
        const wheelRPM = Math.abs((s.vz / P.wheelRadius) * totalRatio) * 60.0 / (2.0 * Math.PI);
        const lowGear = s.gear === 0 || s.gear === 2;
        const launchSlip = (s.throttleApplied > 0.1 && wheelRPM < 4200 && Math.abs(s.vz) < 16) || (lowGear && Math.abs(s.vz) < 11 && wheelRPM < P.idleRPM * 1.15);
        if (launchSlip) {
          s.rpm += (Math.max(wheelRPM, P.idleRPM + 2400 * s.throttleApplied) - s.rpm) * Math.min(1, dt * 8.0);
        } else {
          s.rpm = Math.max(P.idleRPM * 0.65, Math.min(P.revCutRPM + 150, wheelRPM));
        }
        if (!lowGear && Math.abs(s.vz) < 0.8 && s.throttleApplied < 0.05 && s.rpm < P.idleRPM * 0.72) {
          s.engineRunning = false; s.rpm = 0;
        } else if (s.rpm < P.revCutRPM) {
          const effTh = s.gear === 0 ? (Math.abs(s.vz) > 10.5 ? 0 : s.throttleApplied * 0.65) : s.throttleApplied;
          const netTq = engineTorqueNm(s.rpm) * effTh - (1 - effTh) * (0.0026 * s.rpm);
          driveForceRear = (netTq * totalRatio * P.drivetrainEfficiency / P.wheelRadius) * s.clutch;
        }
      }
    }

    const brakeDir = s.vz > 0.15 ? -1 : (s.vz < -0.15 ? 1 : 0);
    const fBrake = P.brakePeakForce * s.brakeApplied;
    const fzReqFront = fBrake * setup.frontBrakeFraction * brakeDir;
    const fzReqRear = driveForceRear + fBrake * (1 - setup.frontBrakeFraction) * brakeDir;

    const groundSpeed = Math.hypot(s.vx, s.vz);
    const rollingSpeed = Math.abs(s.vz);
    const latSpeedScale = rollingSpeed < 0.55 ? 0 : Math.min(1, (rollingSpeed - 0.55) / 3.2);
    const vAbs = Math.max(rollingSpeed, 3.0);
    const alphaF = Math.atan2(s.vx + s.yawRate * P.frontCG, vAbs) - s.steerWheelAngle * (s.vz >= -0.5 ? 1 : -1);
    const alphaR = Math.atan2(s.vx - s.yawRate * P.rearCG, vAbs);

    const maxFLong = fzFront * muBase, maxFLat = fzFront * muFrontLat;
    const maxRLong = fzRear * muBase, maxRLat = fzRear * muRearLat;
    const fzFAct = Math.max(-maxFLong, Math.min(maxFLong, fzReqFront));
    const fRemain = Math.sqrt(Math.max(0, 1 - (fzFAct / Math.max(maxFLong, 1)) ** 2));
    let fxF = -biasPlyLateral(alphaF, 8.8) * maxFLat * Math.max(0.50, fRemain) * latSpeedScale;

    const fzRAct = Math.max(-maxRLong, Math.min(maxRLong, fzReqRear));
    const rRemain = Math.sqrt(Math.max(0, 1 - (fzRAct / Math.max(maxRLong, 1)) ** 2));
    const powOS = (s.throttleApplied > 0.72 && fzReqRear > maxRLong * 0.78) ? 0.85 : 1.0;
    let fxR = -biasPlyLateral(alphaR, 11.2) * maxRLat * Math.max(0.58, rRemain) * powOS * latSpeedScale;

    const stalledCrawl = !s.engineRunning && rollingSpeed < 1.5;
    if (stalledCrawl) {
      fxF = 0; fxR = 0;
      s.vx *= Math.exp(-9.5 * dt); s.vz *= Math.exp(-7.5 * dt); s.yawRate *= Math.exp(-11.0 * dt);
      if (groundSpeed < 0.25 && Math.abs(s.yawRate) < 0.03) { s.vx = 0; s.vz = 0; s.yawRate = 0; }
    } else if (groundSpeed < 0.35 && Math.abs(fzReqRear) < 120 && s.throttleApplied < 0.05) {
      s.vx = 0; s.vz = 0; s.yawRate = 0; fxF = 0; fxR = 0;
    } else if (Math.abs(s.vz) < 1.2 && s.throttleApplied < 0.05 && s.brakeApplied > 0.05) {
      s.vx *= Math.exp(-12.0 * dt); s.vz *= Math.exp(-12.0 * dt); s.yawRate *= Math.exp(-14.0 * dt); fxF = 0; fxR = 0;
    }

    let extraYawDamp = 0;
    if (groundSpeed > 3.0) {
      const straightBrake = s.brakeApplied > 0.25 && Math.abs(s.steerInputSmoothed) < 0.25;
      extraYawDamp = -s.yawRate * (input.casEnabled ? 520 : (straightBrake ? 1050 : 210));
    }

    s.frontSlip = Math.min(1.5, Math.abs(alphaF) / 0.19) * (Math.abs(s.vz) > 4 ? 1 : 0);
    s.rearSlip = Math.min(1.5, Math.max(Math.abs(alphaR) / 0.19, Math.abs(fzReqRear) / Math.max(maxRLong, 1) - 0.85)) * (Math.abs(s.vz) > 4 ? 1 : 0);

    const spd = Math.hypot(s.vx, s.vz);
    const aeroDrag = 0.5 * P.airDensity * P.dragCoeff * P.frontalArea * spd * spd;
    const fDragZ = spd > 0.01 ? -aeroDrag * (s.vz / spd) : 0;
    const fDragX = spd > 0.01 ? -aeroDrag * (s.vx / spd) : 0;
    const grassDrag = (s.onGrassLeft && s.onGrassRight) ? 1850 : ((s.onGrassLeft || s.onGrassRight) ? 680 : 0);
    const fRollZ = -(s.vz > 0.2 ? totalWeight * P.rollingResist : (s.vz < -0.2 ? -totalWeight * P.rollingResist : 0)) - s.vz * (grassDrag * 0.04);
    const fSlopeZ = -totalWeight * Math.sin(Math.atan(s.trackSlope));

    const cosS = Math.cos(s.steerWheelAngle), sinS = Math.sin(s.steerWheelAngle);
    const fxFB = fxF * cosS, fzFB = fzFAct - fxF * sinS;
    const totalFx = fxFB + fxR + fDragX;
    const totalFz = fzFB + fzRAct + fDragZ + fRollZ + fSlopeZ;
    const yawTorque = P.frontCG * fxFB - P.rearCG * fxR + extraYawDamp;

    s.vx += (totalFx / P.mass - s.yawRate * s.vz) * dt;
    s.vz += (totalFz / P.mass + s.yawRate * s.vx) * dt;
    s.yawRate = (s.yawRate + (yawTorque / P.yawInertia) * dt) * Math.exp(-0.18 * dt);
    if (Math.abs(s.vz) < 3.0 && !stalledCrawl) {
      const maxKin = Math.abs(s.vz) / P.wheelbase * Math.abs(Math.tan(s.steerWheelAngle)) + (Math.abs(s.vz) < 0.4 ? 0 : 0.02);
      if (Math.abs(s.yawRate) > maxKin) s.yawRate = Math.sign(s.yawRate) * maxKin;
    }
    s.yaw = (s.yaw + s.yawRate * dt) % (2 * Math.PI);
    if (s.yaw < 0) s.yaw += 2 * Math.PI;
    if (Math.abs(s.vz) < 0.08 && Math.abs(s.vx) < 0.08 && s.throttleApplied < 0.02) { s.vz = 0; s.vx = 0; }

    const cy = Math.cos(s.yaw), sy = Math.sin(s.yaw);
    s.x += (cy * s.vx + sy * s.vz) * dt;
    s.z += (-sy * s.vx + cy * s.vz) * dt;

    const trueLongA = totalFz / P.mass, trueLatA = totalFx / P.mass;
    s.longitudinalAccel += (trueLongA - s.longitudinalAccel) * Math.min(1, dt * 10.0);
    s.longG = trueLongA / P.gravity; s.latG = trueLatA / P.gravity;
    const tPitch = s.longG * 0.032 + Math.atan(s.trackSlope) * 0.92;
    const tRoll = s.latG * 0.032;
    s.pitch += (tPitch - s.pitch) * Math.min(1, dt * 10.0);
    s.roll += (tRoll - s.roll) * Math.min(1, dt * 10.0);

    const proj = track.project(s.x, s.z, s.segmentIndex);
    s.segmentIndex = proj.index; s.segmentT = proj.t; s.trackS = proj.s;
    s.latOffset = proj.latOffset; s.trackSlope = proj.slope;

    if (s.onGrassLeft || s.onGrassRight) {
      rngBox.v = (Math.imul(rngBox.v, 1664525) + 1013904223) >>> 0;
      const jit = ((rngBox.v >>> 16) & 0xFF) / 255.0;
      s.bumpIntensity = Math.min(1, (Math.abs(s.vz) / 40.0) * (0.45 + 0.55 * jit));
      if (s.rideHeight <= 0.001 && jit > 0.88 && Math.abs(s.vz) > 12.0) s.verticalVel = 0.65 * jit;
    } else if (s.onKerbLeft || s.onKerbRight) {
      s.bumpIntensity = Math.min(0.7, Math.abs(s.vz) / 50.0) * 0.55;
    } else s.bumpIntensity = 0;

    if (s.rideHeight > 0 || s.verticalVel > 0) {
      s.verticalVel -= P.gravity * 1.4 * dt;
      s.rideHeight += s.verticalVel * dt;
      if (s.rideHeight <= 0) { s.rideHeight = 0; s.verticalVel = 0; }
    }
    s.y = proj.y + s.rideHeight;

    // Solid trees
    if (Math.abs(s.latOffset) > track.halfWidth + TrackData.minTreeRunOff - 2.2) {
      const carR = 1.02;
      for (const tree of track.trees) {
        const dx = s.x - tree.x, dz = s.z - tree.z, minD = carR + tree.trunkRadius;
        const d2 = dx * dx + dz * dz;
        if (d2 < minD * minD) {
          const d = Math.max(1e-4, Math.sqrt(d2)), nx = dx / d, nz = dz / d;
          s.x = tree.x + nx * (minD + 0.08); s.z = tree.z + nz * (minD + 0.08);
          const wx = cy * s.vx + sy * s.vz, wz = -sy * s.vx + cy * s.vz;
          const vn = wx * nx + wz * nz, speed = Math.hypot(wx, wz);
          if (vn < 0) {
            const nwx = wx - 1.32 * vn * nx, nwz = wz - 1.32 * vn * nz;
            s.vx = (cy * nwx - sy * nwz) * 0.48; s.vz = (sy * nwx + cy * nwz) * 0.48;
            s.yawRate += (nx * wz - nz * wx) * 0.045;
          }
          s.impactForce = Math.max(s.impactForce, Math.min(1, Math.max(0.42, speed / 12.0)));
          if (speed > 11.5) { s.fenceCrashTimer = 1.9; s.impactForce = 1.0; }
          break;
        }
      }
    }

    // Solid perimeter catch fence
    const fenceLimit = track.halfWidth + TrackData.fenceRunOff - 0.85;
    if (Math.abs(s.latOffset) > fenceLimit) {
      const samp = track.sample(proj.index, proj.t);
      const sideSign = s.latOffset > 0 ? 1 : -1;
      const cl = sideSign * (fenceLimit - 0.08);
      s.x = samp.x + samp.rx * cl; s.z = samp.z + samp.rz * cl; s.latOffset = cl;
      const wx = cy * s.vx + sy * s.vz, wz = -sy * s.vx + cy * s.vz;
      const outward = (wx * samp.rx + wz * samp.rz) * sideSign;
      const impactSpd = Math.max(0, outward) + Math.abs(s.vz * 0.30);
      if (outward > 0) {
        const rxO = samp.rx * sideSign, rzO = samp.rz * sideSign;
        const nwx = wx - 1.38 * outward * rxO, nwz = wz - 1.38 * outward * rzO;
        s.vx = (cy * nwx - sy * nwz) * 0.62; s.vz = (sy * nwx + cy * nwz) * 0.62;
      } else s.vz *= 0.68;
      if (impactSpd > 16.0) { s.fenceCrashTimer = 1.9; s.impactForce = 1.0; s.yawRate += -sideSign * 1.4; }
      else { s.impactForce = Math.max(s.impactForce, Math.min(0.88, Math.max(0.32, impactSpd / 16.0))); s.yawRate += -sideSign * Math.min(0.8, impactSpd * 0.06); }
    }
  }

  function computeDemoInput(player, track, racingLine) {
    const inp = { steer: 0, throttle: 0, brake: 0, starter: false, shiftUp: false, shiftDown: false, digitalSteer: false, casEnabled: true };
    if (!player.engineRunning) { inp.starter = true; return inp; }
    if (player.gear < 2) { inp.shiftUp = true; return inp; }
    const v = Math.max(0, player.vz);
    const line = racingLine.conservative;
    const lookDist = Math.max(8.2, Math.min(26.0, 6.8 + v * 0.31));
    let accDist = 0, lookSeg = player.segmentIndex, steps = 0;
    while (accDist < lookDist && steps < 40) { accDist += Math.max(1.0, track.points[lookSeg].ds); lookSeg = track.wrapIndex(lookSeg + 1); steps++; }
    const targetPt = line[lookSeg];
    const dx = targetPt.x - player.x, dz = targetPt.z - player.z;
    const dist = Math.max(2.0, Math.hypot(dx, dz));
    let alpha = Math.atan2(dx, dz) - player.yaw;
    while (alpha > Math.PI) alpha -= 2 * Math.PI;
    while (alpha < -Math.PI) alpha += 2 * Math.PI;

    const vSteer = Math.max(7.0, v);
    const curLock = Math.min(P.maxSteerAngle, Math.atan(P.wheelbase * 1.70 * P.gravity / (vSteer * vSteer)) + 0.042);
    const ppCurv = 2.0 * Math.sin(alpha) / dist;
    const ppAngle = Math.atan(P.wheelbase * ppCurv);
    const excessYaw = player.yawRate - v * ppCurv;
    const desiredRatio = Math.max(-1, Math.min(1, (ppAngle / Math.max(0.04, curLock)) - excessYaw * 0.18));
    const mag = Math.abs(desiredRatio);
    const rawMag = mag < 1e-4 ? 0 : Math.min(1, 0.02 + ((-0.42 + Math.sqrt(0.42 * 0.42 + 4 * 0.58 * mag)) / (2 * 0.58)) * 0.98);
    inp.steer = desiredRatio < 0 ? -rawMag : rawMag;

    const roadCurv = Math.abs(track.points[player.segmentIndex].curvature);
    let vLimit = Math.min(line[player.segmentIndex].speed * 0.85, 67.0);
    if (roadCurv > 0.020) vLimit = Math.min(vLimit, Math.sqrt(0.94 * P.gravity / roadCurv));
    let scanDist = 0, scanSeg = player.segmentIndex;
    for (let k = 0; k < 68; k++) {
      scanDist += Math.max(1.0, track.points[scanSeg].ds);
      scanSeg = track.wrapIndex(scanSeg + 1);
      const aheadCurv = Math.abs(track.points[scanSeg].curvature);
      let vAhead = line[scanSeg].speed * 0.85;
      if (aheadCurv > 0.020) vAhead = Math.min(vAhead, Math.sqrt(0.94 * P.gravity / aheadCurv));
      const vAllow = Math.sqrt(vAhead * vAhead + 2.0 * 7.0 * scanDist);
      if (vAllow < vLimit) vLimit = vAllow;
      if (scanDist > 260) break;
    }
    const offRatio = Math.abs(player.latOffset) / Math.max(1.0, track.halfWidth - 0.8);
    if (offRatio > 0.80) vLimit *= Math.max(0.65, 1.0 - (offRatio - 0.80));

    const slideScale = Math.max(0.20, 1.0 - Math.max(0, Math.abs(excessYaw) - 0.18) * 1.8 - Math.max(0, Math.abs(player.vx) - 2.2) * 0.25);
    const brakeCapSteer = Math.max(0.45, 1.0 - Math.max(0, Math.abs(desiredRatio) - 0.30) * 0.70);
    const vErr = vLimit - v;
    if (vErr > 2.0) { inp.throttle = (Math.abs(alpha) > 0.20 ? 0.55 : 1.0) * slideScale; inp.brake = 0; }
    else if (vErr > -0.8) { inp.throttle = Math.max(0.14, Math.min(0.85, 0.30 + (vErr + 0.8) * 0.18)) * slideScale; inp.brake = 0; }
    else { inp.throttle = 0; inp.brake = Math.min(0.95 * brakeCapSteer, (-vErr - 0.5) / 6.5); }

    if (player.rpm > 9800 && player.gear < 6) inp.shiftUp = true;
    else if (player.rpm < 4800 && player.gear > 2) inp.shiftDown = true;
    return inp;
  }

  // Warm non-buzzy Web Audio V8 Engine Synthesizer matching V8PulseEngine.swift
  class V8AudioEngine {
    constructor() {
      this.ctx = null;
      this.node = null;
      this.enabled = true;
      this.active = false;
      this.starterOn = false;
      this.targetRPM = 0;
      this.targetThrottle = 0;
      this.tyreSlip = 0;
      this.bump = 0;
      this.crashPulse = 0;
      this.rpm = 1400; this.th = 0; this.prevTh = 0; this.level = 0;
      this.crankPhase = 0; this.starterPhase = 0; this.starterCrank = 0; this.starterSpeed = 0;
      this.crackle = 0; this.lp1 = 0; this.lp2 = 0; this.lp3 = 0; this.noiseLP = 0;
      this.rng = 17;
    }
    unlock() {
      if (this.ctx) { if (this.ctx.state === 'suspended') this.ctx.resume().catch(() => {}); return; }
      const AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return;
      this.ctx = new AC();
      const bufSize = 1024;
      const node = this.ctx.createScriptProcessor(bufSize, 0, 1);
      node.onaudioprocess = (e) => this.render(e.outputBuffer.getChannelData(0), this.ctx.sampleRate);
      node.connect(this.ctx.destination);
      this.node = node;
    }
    noise() {
      this.rng = (Math.imul(this.rng, 1664525) + 1013904223) >>> 0;
      return (this.rng >>> 8) / 8388608.0 - 1.0;
    }
    render(out, sr) {
      const dt = 1.0 / sr;
      const rpmEase = 1 - Math.exp(-1 / (sr * 0.036));
      const thEase = 1 - Math.exp(-1 / (sr * 0.028));
      const lvEase = 1 - Math.exp(-1 / (sr * 0.040));
      for (let i = 0; i < out.length; i++) {
        if (!this.enabled) { out[i] = 0; continue; }
        const sT = (this.active && this.starterOn) ? 1 : 0;
        this.starterSpeed += (sT - this.starterSpeed) * (sT ? 0.00022 : 0.0006);
        let crank = 0;
        if (this.starterSpeed >= 0.02) {
          this.starterCrank = (this.starterCrank + this.starterSpeed * 280 / 60 / sr) % 1;
          this.starterPhase = (this.starterPhase + this.starterSpeed * 280 / 60 * 44 / sr) % 1;
          const chug = 0.65 + 0.35 * Math.sin(2 * Math.PI * this.starterCrank * 8);
          crank = (Math.sin(2 * Math.PI * this.starterPhase) * 0.8 + Math.sin(4 * Math.PI * this.starterPhase) * 0.2) * this.starterSpeed * chug * 0.06;
        }
        const on = this.active && this.targetRPM > 250;
        this.level += ((on ? 1 : 0) - this.level) * lvEase;
        let eng = 0;
        if (this.level > 0.0005) {
          if (on) {
            this.rpm += (Math.max(this.targetRPM, 750) - this.rpm) * rpmEase;
            const tt = Math.max(0, Math.min(1, this.targetThrottle));
            this.th += (tt - this.th) * thEase;
            if (this.prevTh - this.th > 0.004 && this.rpm > 4800 && this.noise() > 0.90) this.crackle = Math.max(this.crackle, 0.22 + 0.16 * Math.abs(this.noise()));
            this.prevTh = this.th;
          }
          this.crackle *= Math.exp(-dt * 28);
          const cycleHz = this.rpm / 120.0;
          this.crankPhase = (this.crankPhase + cycleHz * dt) % 1;
          const p = this.crankPhase * 2 * Math.PI;
          const load = 0.28 + 0.72 * this.th;
          const rn = Math.min(1, Math.max(0, (this.rpm - 1400) / 9200));
          let raw = Math.sin(p) * (0.14 - 0.05 * rn)
                  + Math.sin(p * 2) * (0.36 - 0.12 * rn)
                  + Math.sin(p * 4 + 0.35) * (0.48 - 0.10 * rn)
                  + Math.sin(p * 6 + 0.9) * (0.12 + 0.05 * rn)
                  + Math.sin(p * 8) * (0.50 + 0.16 * rn)
                  + Math.sin(p * 12 + 0.5) * (0.04 + 0.04 * load * rn)
                  + Math.sin(p * 16 + 1.1) * (0.03 * load + 0.025 * rn);
          raw = Math.tanh(raw * (0.58 + 0.32 * load));
          const n = this.noise();
          this.noiseLP += (n - this.noiseLP) * 0.08;
          raw += this.noiseLP * (0.05 + 0.07 * load) + this.crackle * Math.tanh(n * 2) * 0.25;
          // 3-pole warm low-pass roll-off (480 Hz idle -> 1.52 kHz flat out, zero wasp buzz!)
          const cutoff = 480 + 1040 * Math.pow(rn, 0.85) * (0.65 + 0.35 * load);
          const alpha = 1 - Math.exp(-2 * Math.PI * cutoff * dt);
          this.lp1 += (raw - this.lp1) * alpha;
          this.lp2 += (this.lp1 - this.lp2) * alpha;
          this.lp3 += (this.lp2 - this.lp3) * alpha;
          eng = this.lp3 * 0.32 * this.level;
        }
        let sfx = 0;
        if (this.active && this.tyreSlip > 0.08) sfx += this.noiseLP * Math.min(0.08, this.tyreSlip * 0.05);
        if (this.active && this.bump > 0.05) sfx += this.noise() * this.bump * 0.045;
        if (this.crashPulse > 0.01) { sfx += this.noise() * this.crashPulse * 0.28; this.crashPulse *= Math.exp(-dt * 7.5); }
        out[i] = Math.max(-0.9, Math.min(0.9, eng + crank + sfx));
      }
    }
  }

  window.F1Core = {
    TRACK_ORDER, LIVERIES, RACE_CLASSES, makeGrid, CarSetup, TrackData,
    buildRacingLine, PhysicsConst: P, makeCarState, placeCar, stepPhysics,
    computeDemoInput, gearDisplay, shapeSteer, V8AudioEngine,
  };
})();

/* F1 GP 65 — WebGL2 Real-Time 3D PBR Renderer
 * Faithful port of MetalShaders.swift, MetalMeshes.swift & MetalRenderer.swift (v1.3).
 */
(() => {
  'use strict';

  // ---- Column-major 4x4 matrix math (LH matching Metal NDC mapped cleanly to WebGL z in [-1, 1]) ----
  const M4 = {
    identity() {
      return new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
    },
    mul(a, b) {
      const o = new Float32Array(16);
      for (let c = 0; c < 4; c++) {
        for (let r = 0; r < 4; r++) {
          o[c * 4 + r] = a[0 * 4 + r] * b[c * 4 + 0]
            + a[1 * 4 + r] * b[c * 4 + 1]
            + a[2 * 4 + r] * b[c * 4 + 2]
            + a[3 * 4 + r] * b[c * 4 + 3];
        }
      }
      return o;
    },
    translation(x, y, z) {
      const m = M4.identity();
      m[12] = x; m[13] = y; m[14] = z;
      return m;
    },
    scale(x, y, z) {
      const m = M4.identity();
      m[0] = x; m[5] = y; m[10] = z;
      return m;
    },
    rotYaw(yaw) {
      const c = Math.cos(yaw), s = Math.sin(yaw);
      return new Float32Array([c, 0, -s, 0, 0, 1, 0, 0, s, 0, c, 0, 0, 0, 0, 1]);
    },
    rotPitch(pitch) {
      const c = Math.cos(pitch), s = Math.sin(pitch);
      return new Float32Array([1, 0, 0, 0, 0, c, -s, 0, 0, s, c, 0, 0, 0, 0, 1]);
    },
    rotRoll(roll) {
      const c = Math.cos(roll), s = Math.sin(roll);
      return new Float32Array([c, -s, 0, 0, s, c, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
    },
    model(pos, yaw, pitch = 0, roll = 0, sx = 1, sy = 1, sz = 1) {
      let m = M4.mul(M4.translation(pos[0], pos[1], pos[2]), M4.rotYaw(yaw));
      if (pitch) m = M4.mul(m, M4.rotPitch(pitch));
      if (roll) m = M4.mul(m, M4.rotRoll(roll));
      if (sx !== 1 || sy !== 1 || sz !== 1) m = M4.mul(m, M4.scale(sx, sy, sz));
      return m;
    },
    lookAtLH(eye, target, up = [0, 1, 0]) {
      const zx = target[0] - eye[0], zy = target[1] - eye[1], zz = target[2] - eye[2];
      const zl = Math.hypot(zx, zy, zz) || 1;
      const z = [zx / zl, zy / zl, zz / zl];
      const xx = up[1] * z[2] - up[2] * z[1];
      const xy = up[2] * z[0] - up[0] * z[2];
      const xz = up[0] * z[1] - up[1] * z[0];
      const xl = Math.hypot(xx, xy, xz) || 1;
      const x = [xx / xl, xy / xl, xz / xl];
      const y = [z[1] * x[2] - z[2] * x[1], z[2] * x[0] - z[0] * x[2], z[0] * x[1] - z[1] * x[0]];
      return new Float32Array([
        x[0], y[0], z[0], 0,
        x[1], y[1], z[1], 0,
        x[2], y[2], z[2], 0,
        -(x[0] * eye[0] + x[1] * eye[1] + x[2] * eye[2]),
        -(y[0] * eye[0] + y[1] * eye[1] + y[2] * eye[2]),
        -(z[0] * eye[0] + z[1] * eye[1] + z[2] * eye[2]),
        1,
      ]);
    },
    perspectiveLH(fovY, aspect, near, far) {
      const ys = 1.0 / Math.tan(fovY * 0.5);
      const xs = ys / Math.max(0.1, aspect);
      const A = (far + near) / (far - near);
      const B = (-2 * far * near) / (far - near);
      return new Float32Array([
        xs, 0, 0, 0,
        0, ys, 0, 0,
        0, 0, A, 1,
        0, 0, B, 0,
      ]);
    },
  };

  function norm3(v) { const l = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l]; }
  function cross3(a, b) { return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; }
  function sub3(a, b) { return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; }
  function add3(a, b) { return [a[0] + b[0], a[1] + b[1], a[2] + b[2]]; }
  function scale3(a, s) { return [a[0] * s, a[1] * s, a[2] * s]; }

  // ---- Per-circuit visual themes matching CircuitVisualTheme ----
  const THEMES = {
    Silverstone65: {
      sunDir: norm3([0.45, 0.62, -0.64]), sunColor: [2.25, 2.08, 1.82],
      hazeDensity: 0.0017, fogColor: [0.73, 0.78, 0.80],
      skyZenith: [0.07, 0.25, 0.58], skyMid: [0.28, 0.56, 0.84], skyHorizon: [0.84, 0.87, 0.86],
      cloudLit: [1.06, 1.04, 1.00], cloudShade: [0.54, 0.60, 0.68], cloudCover: 0.72,
      roadCol: [0.25, 0.255, 0.268, 1], vergeCol: [0.48, 0.43, 0.31, 1],
      grassCol: [0.18, 0.36, 0.13, 1], bankCol: [0.15, 0.30, 0.11, 1], floorCol: [0.16, 0.32, 0.12, 1],
      hillLow: [0.15, 0.31, 0.11, 1], hillHigh: [0.20, 0.38, 0.14, 1],
      kerbA: [0.76, 0.16, 0.14, 1], kerbB: [0.92, 0.90, 0.84, 1],
      fence: 'timber', stand: 'brick', trees: 'balanced',
    },
    BrandsHatch64: {
      sunDir: norm3([0.74, 0.27, -0.61]), sunColor: [2.45, 1.72, 1.15],
      hazeDensity: 0.0022, fogColor: [0.74, 0.68, 0.58],
      skyZenith: [0.09, 0.18, 0.42], skyMid: [0.34, 0.44, 0.64], skyHorizon: [0.92, 0.74, 0.54],
      cloudLit: [1.10, 0.88, 0.66], cloudShade: [0.42, 0.44, 0.54], cloudCover: 0.66,
      roadCol: [0.19, 0.195, 0.208, 1], vergeCol: [0.44, 0.35, 0.22, 1],
      grassCol: [0.13, 0.31, 0.09, 1], bankCol: [0.10, 0.24, 0.075, 1], floorCol: [0.11, 0.25, 0.08, 1],
      hillLow: [0.10, 0.24, 0.08, 1], hillHigh: [0.17, 0.35, 0.11, 1],
      kerbA: [0.80, 0.18, 0.12, 1], kerbB: [0.94, 0.90, 0.78, 1],
      fence: 'green', stand: 'brands', trees: 'dense',
    },
    OultonPark63: {
      sunDir: norm3([-0.62, 0.35, -0.70]), sunColor: [2.05, 1.98, 1.66],
      hazeDensity: 0.0028, fogColor: [0.76, 0.81, 0.79],
      skyZenith: [0.12, 0.27, 0.50], skyMid: [0.36, 0.56, 0.74], skyHorizon: [0.86, 0.89, 0.84],
      cloudLit: [1.04, 1.01, 0.94], cloudShade: [0.56, 0.62, 0.66], cloudCover: 0.58,
      roadCol: [0.18, 0.19, 0.20, 1], vergeCol: [0.38, 0.36, 0.24, 1],
      grassCol: [0.14, 0.38, 0.12, 1], bankCol: [0.11, 0.31, 0.10, 1], floorCol: [0.12, 0.33, 0.10, 1],
      hillLow: [0.11, 0.31, 0.10, 1], hillHigh: [0.19, 0.43, 0.15, 1],
      kerbA: [0.72, 0.14, 0.14, 1], kerbB: [0.95, 0.94, 0.88, 1],
      fence: 'white', stand: 'oulton', trees: 'airy',
    },
    Snetterton63: {
      sunDir: norm3([-0.36, 0.45, 0.82]), sunColor: [1.88, 1.94, 2.02],
      hazeDensity: 0.0024, fogColor: [0.68, 0.73, 0.77],
      skyZenith: [0.14, 0.24, 0.38], skyMid: [0.36, 0.48, 0.60], skyHorizon: [0.76, 0.79, 0.81],
      cloudLit: [0.92, 0.94, 0.96], cloudShade: [0.42, 0.47, 0.54], cloudCover: 0.86,
      roadCol: [0.28, 0.28, 0.285, 1], vergeCol: [0.56, 0.50, 0.33, 1],
      grassCol: [0.20, 0.32, 0.15, 1], bankCol: [0.17, 0.28, 0.13, 1], floorCol: [0.18, 0.29, 0.14, 1],
      hillLow: [0.17, 0.28, 0.13, 1], hillHigh: [0.24, 0.35, 0.17, 1],
      kerbA: [0.14, 0.14, 0.15, 1], kerbB: [0.92, 0.86, 0.28, 1],
      fence: 'concrete', stand: 'hangar', trees: 'sparse',
    },
  };

  // ---- Shaders (GLSL ES 3.00) ----
  const SKY_VERT = `#version 300 es
  out vec2 vNdc;
  void main() {
    vec2 p = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0);
    vNdc = p;
    gl_Position = vec4(p, 0.9999, 1.0);
  }`;

  const SKY_FRAG = `#version 300 es
  precision highp float;
  in vec2 vNdc;
  out vec4 fragColor;
  uniform vec3 uCamFwd, uCamRight, uCamUp, uSunDir, uSunCol;
  uniform vec3 uSkyZenith, uSkyMid, uSkyHorizon, uCloudLit, uCloudShade;
  uniform float uAspect, uTanHalf, uCloudCover, uTime;

  float hash21(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
  float noise2(vec2 p) {
    vec2 i = floor(p), f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i+vec2(1,0)), u.x), mix(hash21(i+vec2(0,1)), hash21(i+vec2(1,1)), u.x), u.y);
  }
  float fbm(vec2 p) {
    float v = 0.0, a = 0.5; mat2 r = mat2(0.8, 0.6, -0.6, 0.8);
    for (int i = 0; i < 4; i++) { v += a * noise2(p); p = r * p * 2.03 + 17.1; a *= 0.5; }
    return v;
  }
  vec3 aces(vec3 x) { return clamp((x * (2.51*x + 0.03)) / (x * (2.43*x + 0.59) + 0.14), 0.0, 1.0); }

  void main() {
    vec3 dir = normalize(uCamFwd + uCamRight * (vNdc.x * uTanHalf * uAspect) + uCamUp * (vNdc.y * uTanHalf));
    float up = clamp(dir.y, 0.0, 1.0);
    vec3 sky = mix(uSkyHorizon, uSkyMid, pow(up, 0.42));
    sky = mix(sky, uSkyZenith, pow(up, 1.35));
    float sunDot = max(dot(dir, normalize(uSunDir)), 0.0);
    sky += uSunCol * 0.22 * pow(sunDot, 5.0) * (1.0 - up * 0.65);
    sky += uSunCol * 0.68 * pow(sunDot, 96.0);
    sky += uSunCol * 2.1 * smoothstep(0.9992, 0.99985, sunDot);
    if (dir.y > 0.025) {
      vec2 uv = dir.xz / (dir.y + 0.16) * 1.35 + vec2(uTime * 0.004, uTime * 0.002);
      float c1 = fbm(uv), c2 = fbm(uv * 2.4 + vec2(4.2, -1.7));
      float th = mix(0.60, 0.34, clamp(uCloudCover, 0.0, 1.0));
      float cl = smoothstep(th, th + 0.32, c1 * 0.72 + c2 * 0.28);
      vec3 cCol = mix(uCloudLit + uSunCol * 0.16 * pow(sunDot, 4.0), uCloudShade, smoothstep(0.35, 0.80, c2) * 0.65);
      sky = mix(sky, cCol, cl * smoothstep(0.025, 0.20, dir.y) * clamp(uCloudCover, 0.2, 0.94));
    }
    if (dir.y < 0.0) sky = mix(uSkyHorizon, vec3(0.10, 0.16, 0.09), clamp(-dir.y * 5.0, 0.0, 1.0));
    fragColor = vec4(aces(sky), 1.0);
  }`;

  const PBR_VERT = `#version 300 es
  precision highp float;
  layout(location=0) in vec4 aPos;
  layout(location=1) in vec4 aNorm; // xyz, w = matID
  layout(location=2) in vec4 aCol;
  layout(location=3) in vec4 aExtra; // u, v, metallic, roughness
  uniform mat4 uViewProj, uModel;
  uniform vec4 uTint;
  out vec3 vWorldPos, vWorldNorm, vLocalPos;
  out vec4 vCol;
  out vec2 vUv;
  out float vMet, vRough, vMat;
  void main() {
    vec4 wp = uModel * vec4(aPos.xyz, 1.0);
    gl_Position = uViewProj * wp;
    vWorldPos = wp.xyz;
    vWorldNorm = normalize((uModel * vec4(aNorm.xyz, 0.0)).xyz);
    vLocalPos = aPos.xyz;
    vCol = (uTint.a > 0.5 && aNorm.w > 2.5 && aNorm.w < 3.5) ? vec4(uTint.rgb, aCol.a) : aCol;
    vUv = aExtra.xy;
    vMet = aExtra.z;
    vRough = aExtra.w;
    vMat = aNorm.w;
  }`;

  const PBR_FRAG = `#version 300 es
  precision highp float;
  in vec3 vWorldPos, vWorldNorm, vLocalPos;
  in vec4 vCol;
  in vec2 vUv;
  in float vMet, vRough, vMat;
  out vec4 fragColor;

  uniform vec3 uCamPos, uSunDir, uSunCol, uFogCol;
  uniform float uHaze, uCrash, uEmissive;
  uniform vec4 uStripeColor;

  float hash21(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
  float noise2(vec2 p) {
    vec2 i = floor(p), f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i+vec2(1,0)), u.x), mix(hash21(i+vec2(0,1)), hash21(i+vec2(1,1)), u.x), u.y);
  }
  float fbm(vec2 p) {
    float v = 0.0, a = 0.5; mat2 r = mat2(0.8, 0.6, -0.6, 0.8);
    for (int i = 0; i < 4; i++) { v += a * noise2(p); p = r * p * 2.03 + 17.1; a *= 0.5; }
    return v;
  }
  vec3 aces(vec3 x) { return clamp((x * (2.51*x + 0.03)) / (x * (2.43*x + 0.59) + 0.14), 0.0, 1.0); }
  float distGGX(float nh, float r) { float a = r*r; float a2 = a*a; float d = nh*nh*(a2-1.0)+1.0; return a2/max(3.14159265*d*d,1e-5); }
  float geoSmith(float nv, float nl, float r) { float k = (r+1.0)*(r+1.0)*0.125; return (nv/max(nv*(1.0-k)+k,1e-5))*(nl/max(nl*(1.0-k)+k,1e-5)); }

  void main() {
    vec3 N = normalize(vWorldNorm);
    vec3 V = normalize(uCamPos - vWorldPos);
    vec3 L = normalize(uSunDir);
    vec3 H = normalize(V + L);
    vec3 albedo = vCol.rgb;
    float met = vMet, rough = clamp(vRough, 0.04, 0.98), alpha = vCol.a;
    int mat = int(vMat + 0.5);
    float clearcoat = 0.0, sss = 0.0;

    if (mat == 1) {
      vec2 tuv = vec2(vUv.x * 6.5, vUv.y);
      float g = noise2(tuv * 2.2) * 0.55 + noise2(tuv * 7.8) * 0.45;
      float wear = exp(-pow((abs(vUv.x) - 0.36) * 3.2, 2.0));
      albedo *= (0.90 + 0.20 * g) * (1.0 - 0.09 * wear);
      rough = clamp(0.78 - 0.10 * wear + 0.10 * (g - 0.5), 0.56, 0.94);
      float dash = step(0.45, fract(vUv.y * 0.065));
      if (abs(vUv.x) < 0.020 && dash > 0.5 && vUv.y > 14.0) { albedo = mix(albedo, vec3(0.84, 0.83, 0.76), 0.65); rough = 0.68; }
      if (abs(abs(vUv.x) - 0.94) < 0.022) albedo = mix(albedo, vec3(0.86, 0.84, 0.76), 0.65);
    } else if (mat == 2) {
      float mac = fbm(vWorldPos.xz * 0.025);
      float mic = noise2(vWorldPos.xz * 1.4);
      float st = 0.92 + 0.08 * sin(vWorldPos.z * 0.28);
      albedo *= mix(0.72, 1.18, mac) * (0.88 + 0.24 * mic) * st;
      rough = clamp(0.88 + 0.08 * (mic - 0.5), 0.78, 0.98);
    } else if (mat == 3) {
      // Per-pixel fwidth-antialiased racing stripe & vertical noseband cap (matches native v1.3!)
      if (uStripeColor.a > 0.5) {
        float lz = vLocalPos.z, ly = vLocalPos.y, ax = abs(vLocalPos.x);
        float dS = 1.0;
        if (lz > 0.51) {
          float onTop = (lz > 0.85 || ly > 0.48) ? 1.0 : 0.0;
          float dCenter = (onTop > 0.5 && ly > 0.30) ? (ax - 0.078) : 1.0;
          float zBand = 1.805 + (0.27 - ly) * 0.14;
          float dBand = zBand - lz;
          float k = 0.095;
          float h = clamp(0.5 + 0.5 * (dBand - dCenter) / k, 0.0, 1.0);
          dS = (lz > 1.40) ? (mix(dBand, dCenter, h) - k * h * (1.0 - h)) : dCenter;
        } else if (lz < -0.40 && lz > -1.62 && ly > 0.44) {
          dS = ax - 0.076;
        }
        float aa = max(fwidth(dS), 0.0022);
        albedo = mix(albedo, uStripeColor.rgb, 1.0 - smoothstep(-aa, aa, dS));
      }
      clearcoat = 0.88;
      rough = clamp(rough, 0.14, 0.26);
    } else if (mat == 4) {
      rough = clamp(rough, 0.08, 0.26);
    } else if (mat == 5) {
      albedo *= (0.85 + 0.30 * noise2(vUv * vec2(18.0, 48.0)));
      rough = 0.82;
    } else if (mat == 6) {
      // RED OXBLOOD LEATHER steering wheel rim (subtle pebble grain & satin sheen — not wood!)
      float grain = noise2(vUv * vec2(26.0, 52.0)) * 0.65 + noise2(vUv * vec2(64.0, 96.0)) * 0.35;
      albedo = mix(vec3(0.28, 0.032, 0.026), vec3(0.50, 0.068, 0.052), grain);
      clearcoat = 0.28;
      rough = 0.44;
    } else if (mat == 7) {
      albedo *= (0.86 + 0.28 * noise2(vWorldPos.xy * 1.8 + vWorldPos.zy * 1.8));
      rough = 0.78;
    } else if (mat == 8) {
      albedo *= (0.70 + 0.58 * fbm(vWorldPos.xy * 0.9 + vWorldPos.z * 0.65));
      rough = 0.84; sss = 0.38;
    } else if (mat == 9) {
      albedo *= (0.84 + 0.32 * noise2(vWorldPos.xz * 7.5 + vWorldPos.y * 5.0));
      rough = 0.88;
    } else if (mat == 10) {
      fragColor = vec4(aces(albedo * 1.35), alpha);
      return;
    } else if (mat == 11) {
      float ndv = abs(dot(N, V));
      float fres = pow(1.0 - ndv, 2.2);
      vec3 Nf = dot(N, V) >= 0.0 ? N : -N;
      vec3 R = reflect(-V, Nf);
      vec3 envRef = mix(vec3(0.45, 0.56, 0.64), vec3(0.92, 0.96, 1.0), clamp(R.y * 0.8 + 0.38, 0.0, 1.0));
      float glint = pow(max(dot(R, L), 0.0), 72.0) * 1.45;
      float band = smoothstep(0.60, 0.96, vUv.y) * 0.14;
      fragColor = vec4(aces(mix(albedo, envRef, 0.68) + vec3(1.0, 0.96, 0.88) * glint), clamp(alpha + fres * 0.34 + glint * 0.36 + band, 0.0, 0.58));
      return;
    } else if (mat == 12) {
      vec2 p = (vUv - 0.5) * 2.0;
      float f = smoothstep(1.0, 0.15, length(p));
      fragColor = vec4(0.01, 0.015, 0.012, alpha * f * f);
      return;
    }

    float nl = max(dot(N, L), 0.0);
    float nv = max(dot(N, V), 0.001);
    float nh = max(dot(N, H), 0.0);
    float vh = max(dot(V, H), 0.0);
    vec3 F0 = mix(vec3(0.04), albedo, met);
    vec3 F = F0 + (1.0 - F0) * pow(1.0 - vh, 5.0);
    vec3 spec = (distGGX(nh, rough) * geoSmith(nv, nl, rough) * F) / max(4.0 * nv * nl, 1e-4);
    vec3 direct = ((1.0 - F) * (1.0 - met) * albedo / 3.14159265 + spec) * uSunCol * nl;

    if (clearcoat > 0.0) {
      float ccF = 0.04 + 0.96 * pow(1.0 - vh, 5.0);
      vec3 R = reflect(-V, N);
      vec3 envRef = mix(vec3(0.18, 0.22, 0.16), vec3(0.55, 0.72, 0.96), clamp(R.y * 0.8 + 0.25, 0.0, 1.0));
      direct += distGGX(nh, 0.08) * ccF * 0.35 * clearcoat * uSunCol * nl + envRef * ccF * clearcoat * 0.55;
    }

    float hemi = clamp(N.y * 0.5 + 0.5, 0.0, 1.0);
    vec3 hemiCol = mix(vec3(0.22, 0.25, 0.19), vec3(0.42, 0.54, 0.72), hemi);
    vec3 amb;
    if (met > 0.5) {
      vec3 R = reflect(-V, N);
      vec3 env = mix(vec3(0.20, 0.24, 0.18), vec3(0.84, 0.90, 1.00), smoothstep(-0.15, 0.65, R.y));
      amb = albedo * (env * (0.94 - rough * 0.36) + pow(max(dot(R, L), 0.0), 42.0) * 1.2) * met + hemiCol * albedo * (1.0 - met);
    } else {
      amb = hemiCol * albedo * 1.08;
    }
    if (sss > 0.0) direct += albedo * uSunCol * pow(clamp(dot(V, -L), 0.0, 1.0), 3.0) * sss * 0.65;

    vec3 col = amb + direct + albedo * uEmissive;
    float dist = length(vWorldPos - uCamPos);
    col = mix(col, uFogCol, clamp(1.0 - exp(-pow(dist * uHaze, 1.35)), 0.0, 0.92));
    if (uCrash > 0.01) col = mix(col, vec3(0.38, 0.34, 0.28), uCrash * 0.45);
    fragColor = vec4(aces(col * 1.12), alpha);
  }`;

  const MIRROR_VERT = `#version 300 es
  precision highp float;
  layout(location=0) in vec4 aPos;
  layout(location=3) in vec4 aExtra;
  uniform mat4 uViewProj, uModel;
  out vec2 vUv;
  void main() {
    gl_Position = uViewProj * (uModel * vec4(aPos.xyz, 1.0));
    vUv = aExtra.xy;
  }`;

  const MIRROR_FRAG = `#version 300 es
  precision highp float;
  in vec2 vUv;
  out vec4 fragColor;
  uniform sampler2D uTex;
  void main() {
    vec3 c = texture(uTex, vUv).rgb;
    float d = length(vUv - 0.5) * 2.0;
    c = c * vec3(0.95, 0.98, 1.0) * (1.0 - smoothstep(0.76, 1.02, d) * 0.22);
    fragColor = vec4(c, 1.0);
  }`;

  const DASH_VERT = `#version 300 es
  out vec2 vUv;
  void main() {
    vec2 p = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0);
    vUv = vec2(p.x * 0.5 + 0.5, p.y * 0.5 + 0.5);
    gl_Position = vec4(p, 0.0, 1.0);
  }`;

  const DASH_FRAG = `#version 300 es
  precision highp float;
  in vec2 vUv;
  out vec4 fragColor;
  uniform sampler2D uTex;
  void main() {
    fragColor = texture(uTex, vUv);
  }`;

  // ---- Geometry builder (16 floats per vertex = 64 bytes) ----
  class MeshBuilder {
    constructor() { this.data = []; }
    tri(p0, p1, p2, n0, n1, n2, col, mat, uv0 = [0, 0], uv1 = [0, 0], uv2 = [0, 0], met = 0, rough = 0.5) {
      if (!n0) {
        const flat = norm3(cross3(sub3(p1, p0), sub3(p2, p0)));
        n0 = flat; n1 = flat; n2 = flat;
      }
      this.data.push(
        p0[0], p0[1], p0[2], 1, n0[0], n0[1], n0[2], mat, col[0], col[1], col[2], col[3], uv0[0], uv0[1], met, rough,
        p1[0], p1[1], p1[2], 1, n1[0], n1[1], n1[2], mat, col[0], col[1], col[2], col[3], uv1[0], uv1[1], met, rough,
        p2[0], p2[1], p2[2], 1, n2[0], n2[1], n2[2], mat, col[0], col[1], col[2], col[3], uv2[0], uv2[1], met, rough
      );
    }
    quad(a, b, c, d, col, mat, uva = [0, 0], uvb = [1, 0], uvc = [1, 1], uvd = [0, 1], met = 0, rough = 0.5) {
      this.tri(a, b, c, null, null, null, col, mat, uva, uvb, uvc, met, rough);
      this.tri(a, c, d, null, null, null, col, mat, uva, uvc, uvd, met, rough);
    }
    box(center, half, yaw, col, mat, met = 0, rough = 0.65) {
      const cy = Math.cos(yaw), sy = Math.sin(yaw);
      const pt = (x, y, z) => {
        const lx = x * half[0], ly = y * half[1], lz = z * half[2];
        return [center[0] + lx * cy + lz * sy, center[1] + ly, center[2] - lx * sy + lz * cy];
      };
      const p000 = pt(-1, -1, -1), p100 = pt(1, -1, -1), p110 = pt(1, 1, -1), p010 = pt(-1, 1, -1);
      const p001 = pt(-1, -1, 1), p101 = pt(1, -1, 1), p111 = pt(1, 1, 1), p011 = pt(-1, 1, 1);
      this.quad(p001, p101, p111, p011, col, mat, [0, 0], [1, 0], [1, 1], [0, 1], met, rough);
      this.quad(p100, p000, p010, p110, col, mat, [0, 0], [1, 0], [1, 1], [0, 1], met, rough);
      this.quad(p101, p100, p110, p111, col, mat, [0, 0], [1, 0], [1, 1], [0, 1], met, rough);
      this.quad(p000, p001, p011, p010, col, mat, [0, 0], [1, 0], [1, 1], [0, 1], met, rough);
      this.quad(p011, p111, p110, p010, col, mat, [0, 0], [1, 0], [1, 1], [0, 1], met, rough);
      this.quad(p000, p100, p101, p001, col, mat, [0, 0], [1, 0], [1, 1], [0, 1], met, rough);
    }
    tube(a, b, r0, r1, segs, col, mat, met = 0, rough = 0.25, caps = true) {
      const rb = r1 === null ? r0 : r1;
      const axis = sub3(b, a);
      const len = Math.hypot(axis[0], axis[1], axis[2]);
      if (len < 1e-4) return;
      const d = scale3(axis, 1 / len);
      const ref = Math.abs(d[1]) < 0.9 ? [0, 1, 0] : [1, 0, 0];
      const u = norm3(cross3(ref, d));
      const v = cross3(d, u);
      const nd = scale3(d, -1);
      for (let i = 0; i < segs; i++) {
        const t0 = (i / segs) * Math.PI * 2, t1 = ((i + 1) / segs) * Math.PI * 2;
        const c0 = Math.cos(t0), s0 = Math.sin(t0), c1 = Math.cos(t1), s1 = Math.sin(t1);
        const n0 = [u[0] * c0 + v[0] * s0, u[1] * c0 + v[1] * s0, u[2] * c0 + v[2] * s0];
        const n1 = [u[0] * c1 + v[0] * s1, u[1] * c1 + v[1] * s1, u[2] * c1 + v[2] * s1];
        const p00 = add3(a, scale3(n0, r0)), p01 = add3(a, scale3(n1, r0));
        const p10 = add3(b, scale3(n0, rb)), p11 = add3(b, scale3(n1, rb));
        this.tri(p00, p01, p11, n0, n1, n1, col, mat, [t0, 0], [t1, 0], [t1, 1], met, rough);
        this.tri(p00, p11, p10, n0, n1, n0, col, mat, [t0, 0], [t1, 1], [t0, 1], met, rough);
        if (caps) {
          this.tri(a, p01, p00, nd, nd, nd, col, mat, [0, 0], [0, 0], [0, 0], met, rough);
          this.tri(b, p10, p11, d, d, d, col, mat, [0, 0], [0, 0], [0, 0], met, rough);
        }
      }
    }
    ellipsoid(c, r, stacks, slices, col, mat, met = 0, rough = 0.65) {
      const pt = (u, v) => {
        const n = [Math.sin(v) * Math.cos(u), Math.cos(v), Math.sin(v) * Math.sin(u)];
        return [[c[0] + n[0] * r[0], c[1] + n[1] * r[1], c[2] + n[2] * r[2]], norm3([n[0] / r[0], n[1] / r[1], n[2] / r[2]])];
      };
      for (let s = 0; s < stacks; s++) {
        const v0 = (s / stacks) * Math.PI, v1 = ((s + 1) / stacks) * Math.PI;
        for (let k = 0; k < slices; k++) {
          const u0 = (k / slices) * Math.PI * 2, u1 = ((k + 1) / slices) * Math.PI * 2;
          const [p00, n00] = pt(u0, v0), [p10, n10] = pt(u1, v0), [p11, n11] = pt(u1, v1), [p01, n01] = pt(u0, v1);
          this.tri(p00, p11, p10, n00, n11, n10, col, mat, [0, 0], [0, 0], [0, 0], met, rough);
          this.tri(p00, p01, p11, n00, n01, n11, col, mat, [0, 0], [0, 0], [0, 0], met, rough);
        }
      }
    }
    torusZ(c, majorR, minorR, majSegs, minSegs, arcStart, arcEnd, sc, col, mat, met = 0, rough = 0.25) {
      const pt = (a, b) => {
        const ca = Math.cos(a), sa = Math.sin(a), cb = Math.cos(b), sb = Math.sin(b);
        const rr = majorR + minorR * cb;
        return [[c[0] + ca * rr * sc[0], c[1] + sa * rr * sc[1], c[2] + minorR * sb * sc[2]], norm3([ca * cb / sc[0], sa * cb / sc[1], sb / sc[2]])];
      };
      for (let i = 0; i < majSegs; i++) {
        const a0 = arcStart + (arcEnd - arcStart) * (i / majSegs);
        const a1 = arcStart + (arcEnd - arcStart) * ((i + 1) / majSegs);
        for (let j = 0; j < minSegs; j++) {
          const b0 = (j / minSegs) * Math.PI * 2, b1 = ((j + 1) / minSegs) * Math.PI * 2;
          const [p00, n00] = pt(a0, b0), [p10, n10] = pt(a1, b0), [p11, n11] = pt(a1, b1), [p01, n01] = pt(a0, b1);
          this.tri(p00, p10, p11, n00, n10, n11, col, mat, [a0, b0], [a1, b0], [a1, b1], met, rough);
          this.tri(p00, p11, p01, n00, n11, n01, col, mat, [a0, b0], [a1, b1], [a0, b1], met, rough);
        }
      }
    }
    upload(gl) {
      if (!this.data.length) return null;
      const arr = new Float32Array(this.data);
      const vao = gl.createVertexArray();
      gl.bindVertexArray(vao);
      const buf = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, buf);
      gl.bufferData(gl.ARRAY_BUFFER, arr, gl.STATIC_DRAW);
      const stride = 64;
      for (let i = 0; i < 4; i++) {
        gl.enableVertexAttribArray(i);
        gl.vertexAttribPointer(i, 4, gl.FLOAT, false, stride, i * 16);
      }
      gl.bindVertexArray(null);
      return { vao, buf, count: arr.length / 16 };
    }
  }

  function compileProgram(gl, vsSrc, fsSrc) {
    const mk = (t, s) => {
      const sh = gl.createShader(t);
      gl.shaderSource(sh, s);
      gl.compileShader(sh);
      if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(sh));
      return sh;
    };
    const p = gl.createProgram();
    gl.attachShader(p, mk(gl.VERTEX_SHADER, vsSrc));
    gl.attachShader(p, mk(gl.FRAGMENT_SHADER, fsSrc));
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
    return p;
  }

  function buildLotus33Meshes(gl) {
    const chrome = [0.88, 0.90, 0.93, 1], alloy = [0.76, 0.78, 0.80, 1];
    const exhaust = [0.74, 0.70, 0.64, 1], brass = [0.88, 0.66, 0.22, 1];
    const dark = [0.05, 0.05, 0.06, 1], tyreCol = [0.045, 0.045, 0.048, 1];
    const brg = [0.025, 0.145, 0.060, 1], white = [0.95, 0.95, 0.91, 1];

    const paintB = new MeshBuilder();
    const sections = [
      [-1.82, 0.140, 0.130, 0.390, 1.00], [-1.58, 0.240, 0.190, 0.390, 1.00],
      [-1.18, 0.320, 0.240, 0.380, 1.00], [-0.68, 0.370, 0.280, 0.360, 1.00],
      [-0.18, 0.380, 0.280, 0.350, 1.00], [0.42, 0.360, 0.252, 0.335, 1.00],
      [0.90, 0.325, 0.222, 0.318, 1.00], [1.28, 0.286, 0.190, 0.300, 0.97],
      [1.56, 0.255, 0.163, 0.286, 0.93], [1.76, 0.229, 0.139, 0.276, 0.89],
      [1.88, 0.209, 0.119, 0.269, 0.86], [1.955, 0.193, 0.103, 0.266, 0.84],
      [1.995, 0.178, 0.090, 0.264, 0.83], [2.008, 0.164, 0.079, 0.264, 0.82],
      [2.002, 0.150, 0.069, 0.264, 0.82], [1.982, 0.141, 0.063, 0.264, 0.82],
      [1.940, 0.136, 0.060, 0.264, 0.82],
    ];
    const ringN = 48;
    const posGrid = sections.map(([z, rx, ry, yc, se], idx) => {
      const r = [];
      for (let k = 0; k < ringN; k++) {
        const ang = (k / ringN) * Math.PI * 2;
        const ca = Math.cos(ang), sa = Math.sin(ang);
        const x = Math.sign(ca) * Math.pow(Math.abs(ca), se) * rx;
        let y = Math.sign(sa) * Math.pow(Math.abs(sa), se) * ry + yc;
        if (sa < -0.45 && idx < 9) y = yc - ry * 0.80 + (sa + 0.45) * ry * 0.18;
        if (z >= -0.36 && z <= 0.46 && sa > 0.56) y -= 0.10;
        r.push([x, y, z]);
      }
      return r;
    });
    const nrmGrid = posGrid.map((row, i) => {
      const ip = Math.max(0, i - 1), inx = Math.min(posGrid.length - 1, i + 1);
      return row.map((_, k) => {
        const kp = (k - 1 + ringN) % ringN, kn = (k + 1) % ringN;
        const dU = sub3(posGrid[i][kn], posGrid[i][kp]);
        const dV = sub3(posGrid[inx][k], posGrid[ip][k]);
        return norm3(cross3(dU, dV));
      });
    });
    for (let i = 0; i < posGrid.length - 1; i++) {
      for (let k = 0; k < ringN; k++) {
        const kn = (k + 1) % ringN;
        paintB.tri(posGrid[i][k], posGrid[i + 1][kn], posGrid[i][kn], nrmGrid[i][k], nrmGrid[i + 1][kn], nrmGrid[i][kn], brg, 3, [0, 0], [0, 0], [0, 0], 0.12, 0.17);
        paintB.tri(posGrid[i][k], posGrid[i + 1][k], posGrid[i + 1][kn], nrmGrid[i][k], nrmGrid[i + 1][k], nrmGrid[i + 1][kn], brg, 3, [0, 0], [0, 0], [0, 0], 0.12, 0.17);
      }
    }
    const tailC = [0, 0.39, -1.84];
    for (let k = 0; k < ringN; k++) {
      const kn = (k + 1) % ringN;
      paintB.tri(tailC, posGrid[0][k], posGrid[0][kn], [0, 0, -1], [0, 0, -1], [0, 0, -1], brg, 3, [0, 0], [0, 0], [0, 0], 0.12, 0.17);
    }
    // Cockpit side coaming lips & sealed forward scuttle
    for (const side of [-1, 1]) {
      const cp = [
        [-0.40, 0.258, 0.312, 0.356, 0.580, 0.540, 0.440],
        [-0.22, 0.268, 0.326, 0.372, 0.596, 0.556, 0.440],
        [0.04, 0.268, 0.328, 0.374, 0.596, 0.552, 0.435],
        [0.28, 0.260, 0.320, 0.366, 0.588, 0.542, 0.425],
        [0.48, 0.236, 0.298, 0.348, 0.574, 0.526, 0.415],
        [0.56, 0.205, 0.272, 0.326, 0.558, 0.506, 0.405],
      ];
      for (let i = 0; i < cp.length - 1; i++) {
        const a = cp[i], b = cp[i + 1];
        const xi0 = side * a[1], xm0 = side * a[2], xo0 = side * a[3];
        const xi1 = side * b[1], xm1 = side * b[2], xo1 = side * b[3];
        if (side > 0) {
          paintB.quad([xi0, a[4], a[0]], [xi1, b[4], b[0]], [xm1, b[5] + 0.025, b[0]], [xm0, a[5] + 0.025, a[0]], brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.18);
          paintB.quad([xm0, a[5] + 0.025, a[0]], [xm1, b[5] + 0.025, b[0]], [xo1, b[6], b[0]], [xo0, a[6], a[0]], brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.18);
          paintB.quad([xi0, a[4] - 0.075, a[0]], [xi1, b[4] - 0.075, b[0]], [xi1, b[4], b[0]], [xi0, a[4], a[0]], brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.22);
        } else {
          paintB.quad([xm0, a[5] + 0.025, a[0]], [xm1, b[5] + 0.025, b[0]], [xi1, b[4], b[0]], [xi0, a[4], a[0]], brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.18);
          paintB.quad([xo0, a[6], a[0]], [xo1, b[6], b[0]], [xm1, b[5] + 0.025, b[0]], [xm0, a[5] + 0.025, a[0]], brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.18);
          paintB.quad([xi0, a[4], a[0]], [xi1, b[4], b[0]], [xi1, b[4] - 0.075, b[0]], [xi0, a[4] - 0.075, a[0]], brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.22);
        }
      }
      paintB.quad([side * 0.320, 0.560, 0.40], [side * 0.320, 0.548, 0.74], [side * 0.345, 0.350, 0.74], [side * 0.345, 0.350, 0.40], brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.18);
    }
    const sp = (t, zo, yd) => [Math.sin(t * 1.25) * 0.348, 0.588 - 0.036 * t * t - yd, 0.56 - 0.16 * t * t + zo];
    for (let i = 0; i < 20; i++) {
      const t0 = -1 + 2 * i / 20, t1 = -1 + 2 * (i + 1) / 20;
      paintB.quad(sp(t0, -0.06, 0.008), sp(t0, 0.18, 0.044), sp(t1, 0.18, 0.044), sp(t1, -0.06, 0.008), brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.18);
      const r0 = sp(t0, -0.06, 0.008), r1 = sp(t1, -0.06, 0.008);
      paintB.quad([r0[0] * 0.94, 0.36, r0[2] - 0.02], r0, r1, [r1[0] * 0.94, 0.36, r1[2] - 0.02], brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.22);
      const f0 = sp(t0, 0.18, 0.044), f1 = sp(t1, 0.18, 0.044);
      paintB.quad(f0, [f0[0] * 0.98, 0.38, f0[2] + 0.04], [f1[0] * 0.98, 0.38, f1[2] + 0.04], f1, brg, 3, [0, 0], [1, 0], [1, 1], [0, 1], 0.16, 0.18);
    }

    // Mechanical details
    const detB = new MeshBuilder();
    detB.ellipsoid([0, 0.264, 1.946], [0.146, 0.068, 0.014], 6, 24, [0.010, 0.012, 0.014, 1], 5, 0, 0.96);
    detB.box([0, 0.36, 0.10], [0.24, 0.08, 0.36], 0, dark, 5, 0, 0.9);
    // Conformal white number roundel seated on curved nose slope
    const sampleNoseTop = (x, z) => {
      let ri = 5; while (ri < 10 && z > sections[ri + 1][0]) ri++;
      const s0 = sections[ri], s1 = sections[ri + 1];
      const vt = Math.max(0, Math.min(1, (z - s0[0]) / Math.max(1e-4, s1[0] - s0[0])));
      const rx = s0[1] + (s1[1] - s0[1]) * vt, ry = s0[2] + (s1[2] - s0[2]) * vt, yc = s0[3] + (s1[3] - s0[3]) * vt, se = s0[4] + (s1[4] - s0[4]) * vt;
      const ang = Math.acos(Math.max(-0.92, Math.min(0.92, x / Math.max(0.05, rx))));
      const ca = Math.cos(ang), sa = Math.sin(ang);
      const px = Math.sign(ca) * Math.pow(Math.abs(ca), se) * rx, py = Math.sign(sa) * Math.pow(Math.abs(sa), se) * ry + yc;
      const sA = sections[Math.min(10, ri + 1)], sB = sections[Math.max(5, ri - 1)];
      const slope = ((sA[3] + sA[2]) - (sB[3] + sB[2])) / Math.max(0.04, sA[0] - sB[0]);
      const nrm = norm3([ca / Math.max(rx, 0.05), sa / Math.max(ry, 0.05), -slope * 0.85]);
      return [[px + nrm[0] * 0.004, py + nrm[1] * 0.004, z + nrm[2] * 0.004], nrm];
    };
    const rndCZ = 1.46, rndRX = 0.118, rndRZ = 0.148;
    const rndC = sampleNoseTop(0, rndCZ);
    for (let ri = 0; ri < 3; ri++) {
      const f0 = ri / 3, f1 = (ri + 1) / 3;
      for (let si = 0; si < 24; si++) {
        const a0 = (si / 24) * Math.PI * 2, a1 = ((si + 1) / 24) * Math.PI * 2;
        const p10 = sampleNoseTop(Math.cos(a0) * rndRX * f1, rndCZ + Math.sin(a0) * rndRZ * f1);
        const p11 = sampleNoseTop(Math.cos(a1) * rndRX * f1, rndCZ + Math.sin(a1) * rndRZ * f1);
        if (ri === 0) detB.tri(rndC[0], p11[0], p10[0], rndC[1], p11[1], p10[1], white, 3, [0, 0], [0, 0], [0, 0], 0.04, 0.24);
        else {
          const p00 = sampleNoseTop(Math.cos(a0) * rndRX * f0, rndCZ + Math.sin(a0) * rndRZ * f0);
          const p01 = sampleNoseTop(Math.cos(a1) * rndRX * f0, rndCZ + Math.sin(a1) * rndRZ * f0);
          detB.tri(p00[0], p11[0], p10[0], p00[1], p11[1], p10[1], white, 3, [0, 0], [0, 0], [0, 0], 0.04, 0.24);
          detB.tri(p00[0], p01[0], p11[0], p00[1], p01[1], p11[1], white, 3, [0, 0], [0, 0], [0, 0], 0.04, 0.24);
        }
      }
    }
    for (const side of [-1, 1]) {
      // Inner tub walls
      detB.box([side * 0.268, 0.48, 0.08], [0.012, 0.095, 0.40], 0, [0.24, 0.25, 0.27, 1], 4, 0.45, 0.55);
      // Exposed front & rear tubular wishbones
      detB.tube([side * 0.24, 0.38, 1.28], [side * 0.65, 0.38, 1.18], 0.015, null, 8, chrome, 4, 0.98, 0.10);
      detB.tube([side * 0.24, 0.38, 0.98], [side * 0.65, 0.38, 1.18], 0.015, null, 8, chrome, 4, 0.98, 0.10);
      detB.tube([side * 0.22, 0.20, 1.30], [side * 0.65, 0.19, 1.18], 0.017, null, 8, chrome, 4, 0.98, 0.10);
      detB.tube([side * 0.22, 0.20, 0.94], [side * 0.65, 0.19, 1.18], 0.017, null, 8, chrome, 4, 0.98, 0.10);
      detB.tube([side * 0.24, 0.41, -0.94], [side * 0.68, 0.42, -1.13], 0.017, null, 8, chrome, 4, 0.98, 0.10);
      detB.tube([side * 0.22, 0.41, -1.32], [side * 0.68, 0.42, -1.13], 0.017, null, 8, chrome, 4, 0.98, 0.10);
      detB.tube([side * 0.20, 0.21, -0.90], [side * 0.68, 0.20, -1.13], 0.018, null, 8, chrome, 4, 0.98, 0.10);
      detB.tube([side * 0.20, 0.21, -1.36], [side * 0.68, 0.20, -1.13], 0.018, null, 8, chrome, 4, 0.98, 0.10);
      detB.tube([side * 0.18, 0.31, -1.13], [side * 0.68, 0.315, -1.13], 0.022, null, 8, dark, 4, 0.7, 0.4);
      // V8 cam covers (tucked under rear deck) & 4 brass intake trumpets per bank
      detB.box([side * 0.145, 0.515, -0.82], [0.058, 0.036, 0.25], 0, alloy, 4, 0.9, 0.22);
      for (let j = 0; j < 4; j++) {
        const zt = -0.63 - j * 0.12;
        detB.tube([side * 0.10, 0.58, zt], [side * 0.10, 0.72, zt], 0.018, 0.028, 10, brass, 4, 0.94, 0.20);
      }
      // Exhaust pipes
      detB.tube([side * 0.19, 0.46, -0.95], [side * 0.22, 0.54, -1.55], 0.028, null, 10, exhaust, 4, 0.9, 0.26);
      detB.tube([side * 0.22, 0.54, -1.55], [side * 0.19, 0.56, -1.96], 0.032, null, 10, exhaust, 4, 0.9, 0.26);
      detB.tube([side * 0.17, 0.38, -0.95], [side * 0.19, 0.46, -1.55], 0.025, null, 10, exhaust, 4, 0.9, 0.26);

      // Spun-chrome Raydyot bullet wing mirror pods + stalk + rolled bezel lip
      const podP = [side * 0.356, 0.648, 0.488];
      const baseP = [side * 0.296, 0.562, 0.495];
      const toe = -side * 0.24, ct = Math.cos(toe), st = Math.sin(toe);
      const mp = (lx, ly, lz) => [podP[0] + lx * ct + lz * st, podP[1] + ly, podP[2] - lx * st + lz * ct];
      const mn = (lx, ly, lz) => norm3([lx * ct + lz * st, ly, -lx * st + lz * ct]);
      detB.tube(baseP, mp(0, -0.032, 0.032), 0.011, 0.0085, 10, chrome, 4, 1.0, 0.08);
      const prof = [[0.000, 0.043], [0.006, 0.0452], [0.018, 0.0462], [0.036, 0.0445], [0.056, 0.0392], [0.076, 0.0305], [0.092, 0.0195], [0.102, 0.009], [0.106, 0.0005]];
      const slopes = prof.map((_, k) => {
        const pr = prof[Math.max(0, k - 1)], nx = prof[Math.min(prof.length - 1, k + 1)];
        return (pr[1] - nx[1]) / Math.max(0.001, nx[0] - pr[0]);
      });
      for (let k = 0; k < prof.length - 1; k++) {
        for (let j = 0; j < 24; j++) {
          const a0 = (j / 24) * Math.PI * 2, a1 = ((j + 1) / 24) * Math.PI * 2;
          const c0 = Math.cos(a0), s0 = Math.sin(a0), c1 = Math.cos(a1), s1 = Math.sin(a1);
          const v00 = mp(c0 * prof[k][1], s0 * prof[k][1], prof[k][0]), v01 = mp(c1 * prof[k][1], s1 * prof[k][1], prof[k][0]);
          const v10 = mp(c0 * prof[k + 1][1], s0 * prof[k + 1][1], prof[k + 1][0]), v11 = mp(c1 * prof[k + 1][1], s1 * prof[k + 1][1], prof[k + 1][0]);
          detB.tri(v00, v10, v11, mn(c0, s0, slopes[k]), mn(c0, s0, slopes[k + 1]), mn(c1, s1, slopes[k + 1]), chrome, 4, [0, 0], [0, 0], [0, 0], 1.0, 0.07);
          detB.tri(v00, v11, v01, mn(c0, s0, slopes[k]), mn(c1, s1, slopes[k + 1]), mn(c1, s1, slopes[k]), chrome, 4, [0, 0], [0, 0], [0, 0], 1.0, 0.07);
        }
      }
      // Rolled bezel lip
      for (let j = 0; j < 24; j++) {
        const a0 = (j / 24) * Math.PI * 2, a1 = ((j + 1) / 24) * Math.PI * 2;
        for (let m = 0; m < 8; m++) {
          const b0 = (m / 8) * Math.PI * 2, b1 = ((m + 1) / 8) * Math.PI * 2;
          const lp = (a, b) => { const rr = 0.0418 + 0.0038 * Math.cos(b); return [mp(Math.cos(a) * rr, Math.sin(a) * rr, 0.0038 * Math.sin(b) - 0.001), mn(Math.cos(a) * Math.cos(b), Math.sin(a) * Math.cos(b), Math.sin(b))]; };
          const q0 = lp(a0, b0), q1 = lp(a1, b0), q2 = lp(a1, b1), q3 = lp(a0, b1);
          detB.tri(q0[0], q1[0], q2[0], q0[1], q1[1], q2[1], chrome, 4, [0, 0], [0, 0], [0, 0], 1.0, 0.06);
          detB.tri(q0[0], q2[0], q3[0], q0[1], q2[1], q3[1], chrome, 4, [0, 0], [0, 0], [0, 0], 1.0, 0.06);
        }
      }
    }
    detB.tube([0, 0.30, -1.24], [0, 0.30, -1.72], 0.125, 0.105, 14, alloy, 4, 0.85, 0.30);
    detB.torusZ([0, 0.58, -0.34], 0.21, 0.019, 20, 8, 0, Math.PI, [0.92, 1.22, 1.0], chrome, 4, 0.98, 0.09);
    detB.tube([0, 0.835, -0.34], [0, 0.56, -0.78], 0.015, null, 8, chrome, 4, 0.98, 0.09);

    // Perspex windscreen
    const glassB = new MeshBuilder();
    const wsB = t => [Math.sin(t * 1.24) * 0.322, 0.582 - 0.024 * t * t, 0.562 - 0.195 * t * t];
    const wsT = t => { const b = wsB(t); const f = Math.max(0, 1 - t * t); return [b[0] * 0.96, b[1] + 0.016 + 0.102 * f, b[2] - 0.095 * (0.40 + 0.60 * f)]; };
    for (let i = 0; i < 24; i++) {
      const t0 = -1 + 2 * i / 24, t1 = -1 + 2 * (i + 1) / 24, u0 = i / 24, u1 = (i + 1) / 24;
      const b0 = wsB(t0), b1 = wsB(t1), p0 = wsT(t0), p1 = wsT(t1);
      glassB.quad(b0, p0, p1, b1, [0.76, 0.88, 0.94, 0.20], 11, [u0, 0], [u0, 1], [u1, 1], [u1, 0], 0.05, 0.06);
      detB.tube(add3(b0, [0, 0.002, 0]), add3(b1, [0, 0.002, 0]), 0.009, null, 6, alloy, 4, 0.92, 0.24);
      detB.tube(p0, p1, 0.0036, null, 6, [0.86, 0.92, 0.96, 1], 4, 0.95, 0.12);
    }

    // Mirror glass lenses
    const mkMirror = side => {
      const mb = new MeshBuilder();
      const podP = [side * 0.356, 0.648, 0.488], toe = -side * 0.24, ct = Math.cos(toe), st = Math.sin(toe);
      const mp = (lx, ly, lz) => [podP[0] + lx * ct + lz * st, podP[1] + ly, podP[2] - lx * st + lz * ct];
      const n = norm3([-st, 0, -ct]);
      const r = 0.0392, z = 0.0012, c = mp(0, 0, z);
      for (let i = 0; i < 24; i++) {
        const a0 = (i / 24) * Math.PI * 2, a1 = ((i + 1) / 24) * Math.PI * 2;
        const x0 = Math.cos(a0) * r, y0 = Math.sin(a0) * r, x1 = Math.cos(a1) * r, y1 = Math.sin(a1) * r;
        // WebGL FBO v=1 is top (sky), v=0 is bottom (road); u stays flipped for true mirror horizontal orientation.
        mb.tri(c, mp(x1, y1, z), mp(x0, y0, z), n, n, n, [1, 1, 1, 1], 4, [0.5, 0.5], [0.5 - 0.5 * (x1 / r), 0.5 + 0.5 * (y1 / r)], [0.5 - 0.5 * (x0 / r), 0.5 + 0.5 * (y0 / r)]);
      }
      return mb.upload(gl);
    };

    // Driver
    const drvB = new MeshBuilder();
    drvB.ellipsoid([0, 0.53, -0.04], [0.20, 0.13, 0.14], 7, 10, [0.14, 0.24, 0.38, 1], 5, 0, 0.85);
    drvB.ellipsoid([0, 0.72, -0.07], [0.125, 0.135, 0.13], 8, 12, white, 3, 0, 0.16);
    drvB.torusZ([0, 0.74, 0.01], 0.105, 0.022, 16, 6, 0, Math.PI * 2, [1, 1, 1], dark, 5, 0, 0.45);

    // Wheels (alloy wobbly-web rim faces sit cleanly OUTSIDE the tyre barrel cap!)
    const mkWheel = (radius, width) => {
      const wb = new MeshBuilder(), hw = width * 0.5;
      wb.tube([-hw, 0, 0], [hw, 0, 0], radius, radius, 26, tyreCol, 5, 0, 0.82);
      for (const s of [-1, 1]) {
        wb.tube([s * (hw - 0.010), 0, 0], [s * (hw + 0.004), 0, 0], radius * 0.58, radius * 0.58, 22, alloy, 4, 0.90, 0.22);
        wb.tube([s * (hw + 0.002), 0, 0], [s * (hw + 0.042), 0, 0], 0.042, 0.014, 10, chrome, 4, 0.98, 0.10);
        for (let b = 0; b < 6; b++) {
          const ang = (b / 6) * Math.PI * 2;
          wb.ellipsoid([s * (hw + 0.006), Math.sin(ang) * radius * 0.37, Math.cos(ang) * radius * 0.37], [0.007, 0.028, 0.028], 4, 6, dark, 5, 0, 0.7);
        }
      }
      return wb.upload(gl);
    };

    // Steering wheel (stitched oxblood/red leather & 3-spoke alloy Lotus 33 wheel)
    const swB = new MeshBuilder();
    const oxblood = [0.46, 0.055, 0.045, 1];
    swB.torusZ([0, 0, 0], 0.165, 0.0138, 32, 12, 0, Math.PI * 2, [1, 1, 1], oxblood, 6, 0.02, 0.44);
    for (const ang of [Math.PI * 0.5 + 2.1, Math.PI * 0.5 - 2.1, -Math.PI * 0.5]) {
      swB.tube([0, 0, -0.002], [Math.cos(ang) * 0.158, Math.sin(ang) * 0.158, -0.002], 0.018, 0.012, 8, alloy, 4, 0.92, 0.24);
    }
    swB.tube([0, 0, -0.018], [0, 0, 0.016], 0.038, 0.038, 16, alloy, 4, 0.94, 0.18);
    swB.tube([0, 0, -0.021], [0, 0, -0.016], 0.023, 0.023, 14, [0.96, 0.78, 0.12, 1], 3, 0.1, 0.22);

    // Soft grounded AO contact shadow quads
    const aoB = new MeshBuilder();
    const addAO = (cx, cz, hx, hz, a) => aoB.quad([cx - hx, 0.018, cz - hz], [cx - hx, 0.018, cz + hz], [cx + hx, 0.018, cz + hz], [cx + hx, 0.018, cz - hz], [0, 0, 0, a], 12, [0, 0], [0, 1], [1, 1], [1, 0]);
    addAO(0, 0.05, 0.56, 2.15, 0.58);
    addAO(-0.68, 1.18, 0.22, 0.36, 0.76);
    addAO(0.68, 1.18, 0.22, 0.36, 0.76);
    addAO(-0.70, -1.13, 0.26, 0.40, 0.78);
    addAO(0.70, -1.13, 0.26, 0.40, 0.78);

    const lampB = new MeshBuilder();
    lampB.ellipsoid([0, 0, 0], [0.22, 0.22, 0.22], 6, 8, [1, 1, 1, 1], 4, 0, 0.2);

    return {
      bodyPaint: paintB.upload(gl),
      bodyDetails: detB.upload(gl),
      windscreen: glassB.upload(gl),
      mirrorLeft: mkMirror(-1),
      mirrorRight: mkMirror(1),
      driver: drvB.upload(gl),
      wheelFront: mkWheel(0.29, 0.18),
      wheelRear: mkWheel(0.315, 0.24),
      steeringWheel: swB.upload(gl),
      contactShadow: aoB.upload(gl),
      lampSphere: lampB.upload(gl),
    };
  }

  function buildTrackMeshes(gl, track, racingLine, theme) {
    const rb = new MeshBuilder();
    const pb = new MeshBuilder();
    const gb = new MeshBuilder();
    const n = track.count;
    const hw = track.halfWidth, kw = track.kerbWidthMetres;
    const fenceRO = window.F1Core.TrackData.fenceRunOff;
    const b = track.bounds;

    // 1. Compact road apron + sloped embankments + road ribbon + kerbs + start/finish chequerboard
    const apronW = hw + fenceRO + 3.0;
    for (let i = 0; i < n; i++) {
      const i1 = (i + 1) % n;
      const p0 = track.points[i], p1 = track.points[i1];
      const pt = (p, lat, yOff) => [p.x + p.rx * lat, p.y + yOff, p.z + p.rz * lat];
      const s0 = p0.s, s1 = i1 === 0 ? track.totalLength : p1.s;
      const isSF = i < 2;
      const roadC = isSF ? [0.10, 0.10, 0.11, 1] : theme.roadCol;
      if (isSF) {
        const cols = 10;
        for (let c = 0; c < cols; c++) {
          const u0 = -1 + 2 * c / cols, u1 = -1 + 2 * (c + 1) / cols;
          const col = ((c + i) % 2 === 0) ? [0.92, 0.92, 0.88, 1] : [0.08, 0.08, 0.09, 1];
          rb.quad(pt(p0, u0 * hw, 0.02), pt(p1, u0 * hw, 0.02), pt(p1, u1 * hw, 0.02), pt(p0, u1 * hw, 0.02), col, 5, [0, 0], [0, 1], [1, 1], [1, 0], 0, 0.72);
        }
      } else {
        rb.quad(pt(p0, -hw, 0), pt(p1, -hw, 0), pt(p1, hw, 0), pt(p0, hw, 0), roadC, 1, [-1, s0], [-1, s1], [1, s1], [1, s0], 0, 0.78);
      }
      // Kerbs (+Y upward normal winding!)
      const kCol = (i % 2 === 0) ? theme.kerbA : theme.kerbB;
      if (p0.kerbLeft) rb.quad(pt(p0, -hw, 0.03), pt(p1, -hw, 0.03), pt(p1, -(hw - kw), 0.025), pt(p0, -(hw - kw), 0.025), kCol, 5, [0, 0], [0, 1], [1, 1], [1, 0], 0, 0.65);
      if (p0.kerbRight) rb.quad(pt(p0, hw - kw, 0.025), pt(p1, hw - kw, 0.025), pt(p1, hw, 0.03), pt(p0, hw, 0.03), kCol, 5, [0, 0], [0, 1], [1, 1], [1, 0], 0, 0.65);
      // Compact verge & grass apron + embankment dropping gently below terrain (+Y upward normals!)
      rb.quad(pt(p0, -(hw + 2.4), -0.02), pt(p1, -(hw + 2.4), -0.02), pt(p1, -hw, -0.01), pt(p0, -hw, -0.01), theme.vergeCol, 2, [0, s0], [0, s1], [1, s1], [1, s0], 0, 0.90);
      rb.quad(pt(p0, hw, -0.01), pt(p1, hw, -0.01), pt(p1, hw + 2.4, -0.02), pt(p0, hw + 2.4, -0.02), theme.vergeCol, 2, [0, s0], [0, s1], [1, s1], [1, s0], 0, 0.90);
      rb.quad(pt(p0, -apronW, -0.04), pt(p1, -apronW, -0.04), pt(p1, -(hw + 2.4), -0.02), pt(p0, -(hw + 2.4), -0.02), theme.grassCol, 2, [0, s0], [0, s1], [1, s1], [1, s0], 0, 0.94);
      rb.quad(pt(p0, hw + 2.4, -0.02), pt(p1, hw + 2.4, -0.02), pt(p1, apronW, -0.04), pt(p0, apronW, -0.04), theme.grassCol, 2, [0, s0], [0, s1], [1, s1], [1, s0], 0, 0.94);
      rb.quad(pt(p0, -(apronW + 12), -6.5), pt(p1, -(apronW + 12), -6.5), pt(p1, -apronW, -0.04), pt(p0, -apronW, -0.04), theme.bankCol, 2, [0, s0], [0, s1], [1, s1], [1, s0], 0, 0.95);
      rb.quad(pt(p0, apronW, -0.04), pt(p1, apronW, -0.04), pt(p1, apronW + 12, -6.5), pt(p0, apronW + 12, -6.5), theme.bankCol, 2, [0, s0], [0, s1], [1, s1], [1, s0], 0, 0.95);
    }

    // 2. Continuous 84x84 rolling hillside heightfield strictly clamped below nearby road surfaces (matches MetalMeshes.swift — zero grass in sky!)
    const pad = 280, gridN = 84;
    const minX = b.minX - pad, maxX = b.maxX + pad, minZ = b.minZ - pad, maxZ = b.maxZ + pad;
    const minY = b.minY, maxY = b.maxY;
    const dx = (maxX - minX) / gridN, dz = (maxZ - minZ) / gridN;
    const softSq = 28.0 * 28.0;
    const clearDistSq = (apronW + 24.0) * (apronW + 24.0);
    const refPts = [];
    for (let k = 0; k < n; k += 4) refPts.push(track.points[k]);
    const gridY = new Float32Array((gridN + 1) * (gridN + 1));
    for (let gz = 0; gz <= gridN; gz++) {
      const z = minZ + gz * dz;
      for (let gx = 0; gx <= gridN; gx++) {
        const x = minX + gx * dx;
        let wSum = 0, ySum = 0, nearMinY = Infinity;
        for (let ri = 0; ri < refPts.length; ri++) {
          const p = refPts[ri];
          const px = x - p.x, pz = z - p.z;
          const d2 = px * px + pz * pz;
          const w = 1.0 / (d2 + softSq);
          wSum += w; ySum += w * p.y;
          if (d2 < clearDistSq && p.y < nearMinY) nearMinY = p.y;
        }
        let hVal = ySum / wSum - 0.35;
        // Strictly clamp below nearby tarmac even on steep drops like Brands Hatch 64 Paddock Hill Bend!
        if (nearMinY < Infinity) hVal = Math.min(hVal, nearMinY - 0.42);
        gridY[gz * (gridN + 1) + gx] = hVal;
      }
    }
    const hAt = (ix, iz) => gridY[Math.max(0, Math.min(gridN, iz)) * (gridN + 1) + Math.max(0, Math.min(gridN, ix))];
    const sampleH = (x, z) => {
      const fx = Math.max(0, Math.min(gridN - 0.001, (x - minX) / dx));
      const fz = Math.max(0, Math.min(gridN - 0.001, (z - minZ) / dz));
      const ix = Math.floor(fx), iz = Math.floor(fz);
      const tx = fx - ix, tz = fz - iz;
      return (hAt(ix, iz) * (1 - tx) + hAt(ix + 1, iz) * tx) * (1 - tz)
           + (hAt(ix, iz + 1) * (1 - tx) + hAt(ix + 1, iz + 1) * tx) * tz;
    };
    const vNorm = (ix, iz) => norm3([
      -(hAt(ix + 1, iz) - hAt(ix - 1, iz)) / (2.0 * dx),
      1.0,
      -(hAt(ix, iz + 1) - hAt(ix, iz - 1)) / (2.0 * dz),
    ]);
    const spanY = Math.max(1, maxY - minY);
    for (let gz = 0; gz < gridN; gz++) {
      const z0 = minZ + gz * dz, z1 = z0 + dz;
      for (let gx = 0; gx < gridN; gx++) {
        const x0 = minX + gx * dx, x1 = x0 + dx;
        const h00 = hAt(gx, gz), h10 = hAt(gx + 1, gz), h01 = hAt(gx, gz + 1), h11 = hAt(gx + 1, gz + 1);
        const n00 = vNorm(gx, gz), n10 = vNorm(gx + 1, gz), n01 = vNorm(gx, gz + 1), n11 = vNorm(gx + 1, gz + 1);
        const t = Math.max(0, Math.min(1, ((h00 + h10 + h01 + h11) * 0.25 - minY) / spanY));
        const col = [
          theme.hillLow[0] + (theme.hillHigh[0] - theme.hillLow[0]) * t,
          theme.hillLow[1] + (theme.hillHigh[1] - theme.hillLow[1]) * t,
          theme.hillLow[2] + (theme.hillHigh[2] - theme.hillLow[2]) * t, 1,
        ];
        rb.tri([x0, h00, z0], [x0, h01, z1], [x1, h11, z1], n00, n01, n11, col, 2, [x0 * 0.02, z0 * 0.02], [x0 * 0.02, z1 * 0.02], [x1 * 0.02, z1 * 0.02], 0, 0.94);
        rb.tri([x0, h00, z0], [x1, h11, z1], [x1, h10, z0], n00, n11, n10, col, 2, [x0 * 0.02, z0 * 0.02], [x1 * 0.02, z1 * 0.02], [x1 * 0.02, z0 * 0.02], 0, 0.94);
      }
    }
    // Flat distant meadow horizon plane slightly below minimum track elevation (+Y normal)
    const gSize = 2000, baseFloorY = minY - 2.2;
    rb.quad([-gSize, baseFloorY, -gSize], [-gSize, baseFloorY, gSize], [gSize, baseFloorY, gSize], [gSize, baseFloorY, -gSize], theme.floorCol, 2, [0, 0], [0, 1], [1, 1], [1, 0], 0, 0.95);

    // 3. Solid perimeter fences (unique architecture per circuit!)
    const fDist = hw + fenceRO;
    const fCol = theme.fence === 'white' ? [0.88, 0.88, 0.84, 1]
      : theme.fence === 'green' ? [0.14, 0.28, 0.16, 1]
        : theme.fence === 'concrete' ? [0.60, 0.62, 0.61, 1]
          : [0.34, 0.24, 0.14, 1];
    const railH = theme.fence === 'concrete' ? [0.42, 0.92] : [0.55, 1.02];
    const stepF = 4;
    for (let i = 0; i < n; i += stepF) {
      const i1 = (i + stepF) % n;
      const p0 = track.points[i], p1 = track.points[i1];
      for (const side of [-1, 1]) {
        const ax = p0.x + p0.rx * (side * fDist), az = p0.z + p0.rz * (side * fDist);
        const bx = p1.x + p1.rx * (side * fDist), bz = p1.z + p1.rz * (side * fDist);
        pb.tube([ax, p0.y - 0.3, az], [ax, p0.y + 1.25, az], 0.09, 0.09, 5, fCol, 7, 0, 0.85, false);
        for (const rh of railH) {
          pb.tube([ax, p0.y + rh, az], [bx, p1.y + rh, bz], 0.06, 0.06, 4, fCol, 7, 0, 0.85, false);
        }
      }
      // Occasional hay bales on corners
      if (i % 12 === 0 && Math.abs(p0.curvature) > 0.008) {
        const side = p0.curvature > 0 ? -1 : 1;
        const hx = p0.x + p0.rx * (side * (hw + 6.5)), hz = p0.z + p0.rz * (side * (hw + 6.5));
        pb.box([hx, p0.y + 0.55, hz], [0.95, 0.55, 1.45], Math.atan2(p0.tx, p0.tz), [0.78, 0.68, 0.34, 1], 9, 0, 0.92);
      }
    }

    // 4. Circuit-authentic 3D period grandstands (kind == 0) & pit garages (kind == 1)
    let brickCol, concCol, roofCol, trimCol, pillarCol;
    if (theme.stand === 'brands') {
      brickCol = [0.36, 0.38, 0.40, 1]; concCol = [0.62, 0.62, 0.60, 1];
      roofCol = [0.16, 0.24, 0.32, 1]; trimCol = [0.92, 0.78, 0.26, 1]; pillarCol = [0.14, 0.28, 0.16, 1];
    } else if (theme.stand === 'oulton') {
      brickCol = [0.58, 0.26, 0.20, 1]; concCol = [0.76, 0.73, 0.66, 1];
      roofCol = [0.11, 0.26, 0.14, 1]; trimCol = [0.95, 0.94, 0.88, 1]; pillarCol = [0.92, 0.91, 0.87, 1];
    } else if (theme.stand === 'hangar') {
      brickCol = [0.42, 0.44, 0.46, 1]; concCol = [0.56, 0.56, 0.55, 1];
      roofCol = [0.26, 0.28, 0.30, 1]; trimCol = [0.82, 0.24, 0.16, 1]; pillarCol = [0.22, 0.24, 0.26, 1];
    } else {
      brickCol = [0.50, 0.44, 0.38, 1]; concCol = [0.68, 0.66, 0.60, 1];
      roofCol = [0.18, 0.24, 0.20, 1]; trimCol = [0.88, 0.84, 0.66, 1]; pillarCol = [0.24, 0.26, 0.28, 1];
    }
    const pitDark = [0.10, 0.11, 0.12, 1];
    const plinthCol = [concCol[0] * 0.72, concCol[1] * 0.72, concCol[2] * 0.72, 1];
    for (const st of track.stands) {
      const yaw = st.along || 0;
      const cy = Math.cos(yaw), sy = Math.sin(yaw);
      const loc = (x, y, z) => [st.x + x * cy + z * sy, st.y + y, st.z - x * sy + z * cy];
      // Grounded -5 m foundation plinth
      pb.box(loc(0, -2.5, 0), st.kind === 1 ? [11.0, 2.5, 3.3] : [12.5, 2.5, 4.6], yaw, plinthCol, 7, 0, 0.90);
      if (st.kind === 1) {
        // Low brick-and-concrete pit garages + dark open bays + flat spectator balcony + pit wall
        pb.box(loc(0, 1.85, 1.2), [11.0, 1.85, 2.2], yaw, brickCol, 7, 0, 0.85);
        pb.box(loc(0, 1.45, -1.1), [10.6, 1.45, 0.8], yaw, pitDark, 7, 0, 0.92);
        for (const px of [-10.8, -3.6, 3.6, 10.8]) {
          pb.box(loc(px, 1.85, -1.6), [0.32, 1.85, 1.9], yaw, concCol, 7, 0, 0.80);
        }
        pb.box(loc(0, 3.85, 0.0), [11.4, 0.28, 3.8], yaw, concCol, 7, 0, 0.78);
        pb.box(loc(0, 4.35, -3.55), [11.4, 0.35, 0.16], yaw, trimCol, 9, 0, 0.65);
        pb.box(loc(0, 0.52, -5.1), [11.2, 0.52, 0.22], yaw, concCol, 7, 0, 0.82);
      } else {
        // Open-fronted terraced grandstand with 3 seating tiers, 8 steel pillars, pitched roof & trim
        pb.box(loc(0, 2.2, 0), [12.5, 2.2, 4.6], yaw, brickCol, 7, 0, 0.82);
        for (let tier = 0; tier < 3; tier++) {
          pb.box(loc(0, 3.2 + tier * 1.15, tier * 0.9 - 0.8), [12.2, 0.45, 1.8], yaw, [0.32, 0.30, 0.28, 1], 7, 0, 0.85);
        }
        for (const px of [-11.8, -4.0, 4.0, 11.8]) {
          pb.box(loc(px, 4.1, -4.4), [0.18, 4.1, 0.18], yaw, pillarCol, 4, 0.6, 0.45);
          pb.box(loc(px, 4.1,  4.4), [0.14, 4.1, 0.14], yaw, pillarCol, 4, 0.6, 0.45);
        }
        pb.box(loc(0, 8.2, 0), [13.2, 0.38, 5.4], yaw, roofCol, 7, 0, 0.65);
        pb.box(loc(0, 7.82, 0), [13.25, 0.22, 5.45], yaw, trimCol, 9, 0, 0.60);
      }
    }

    // 5. Lush multi-lobe English broadleaves & 4-tier Scots pines matching MetalMeshes.swift
    const barkDark = [0.22, 0.15, 0.09, 1], pineBark = [0.26, 0.17, 0.11, 1];
    const hScale = theme.trees === 'dense' ? 1.12 : (theme.trees === 'airy' ? 1.24 : (theme.trees === 'sparse' ? 0.88 : 1.0));
    for (let ti = 0; ti < track.trees.length; ti++) {
      const tr = track.trees[ti];
      const ty = Math.min(tr.y, sampleH(tr.x, tr.z) + 0.35) - 0.28;
      const h = Math.max(5.5, Math.min(19.5, tr.height * hScale));
      const r0 = tr.trunkRadius;
      const yaw = ((ti * 137) % 360) * (Math.PI / 180);
      const cy = Math.cos(yaw), sy = Math.sin(yaw);
      const rot = (x, y, z) => [tr.x + x * cy - z * sy, ty + y, tr.z + x * sy + z * cy];

      const isConifer = theme.trees === 'dense' ? (tr.kind % 3 === 2)
        : theme.trees === 'airy' ? (tr.kind % 7 === 6)
          : theme.trees === 'sparse' ? (tr.kind % 2 === 0)
            : (tr.kind % 4 === 2);
      if (isConifer) {
        const ns = theme.trees === 'dense' ? 1.0 : 0.92;
        pb.tube(rot(0, 0, 0), rot(0, h * 0.22, 0), r0 * 1.25, r0 * 0.85, 7, pineBark, 7, 0, 0.94, false);
        pb.tube(rot(0, h * 0.22, 0), rot(0, h * 0.86, 0), r0 * 0.85, r0 * 0.20, 6, pineBark, 7, 0, 0.94, false);
        const nd = theme.trees === 'sparse' ? [0.11, 0.21, 0.12, 1] : [0.07, 0.19, 0.08, 1];
        const nm = [nd[0] * 1.22, nd[1] * 1.24, nd[2] * 1.15, 1];
        const nl = [nd[0] * 1.55, nd[1] * 1.50, nd[2] * 1.25, 1];
        const tiers = [[0.28, 0.50, 0.23, 0.08, nd], [0.42, 0.64, 0.19, 0.06, nm], [0.56, 0.78, 0.15, 0.04, nm], [0.70, 0.93, 0.11, 0.01, nl]];
        for (const [y0, y1, rr0, rr1, col] of tiers) {
          pb.tube(rot(0, h * y0, 0), rot(0, h * y1, 0), h * rr0 * ns, h * rr1 * ns, 8, col, 8, 0, 0.86, true);
        }
      } else {
        const isBirch = theme.trees === 'airy' && tr.kind % 3 === 1;
        const trunkC = isBirch ? [0.76, 0.74, 0.68, 1] : barkDark;
        const fork = rot(h * 0.025, h * 0.34, h * 0.015);
        pb.tube(rot(0, 0, 0), rot(0, h * 0.10, 0), r0 * 1.45, r0 * 1.00, 7, trunkC, 7, 0, 0.95, false);
        pb.tube(rot(0, h * 0.10, 0), fork, r0 * 1.00, r0 * 0.68, 6, trunkC, 7, 0, 0.94, false);
        pb.tube(fork, rot(h * 0.17, h * 0.56, h * 0.09), r0 * 0.48, r0 * 0.18, 5, trunkC, 7, 0, 0.94, false);
        pb.tube(fork, rot(-h * 0.15, h * 0.54, h * 0.12), r0 * 0.46, r0 * 0.18, 5, trunkC, 7, 0, 0.94, false);
        pb.tube(fork, rot(h * 0.02, h * 0.60, -h * 0.16), r0 * 0.44, r0 * 0.16, 5, trunkC, 7, 0, 0.94, false);
        const lb = theme.trees === 'dense' ? (tr.kind % 3 === 0 ? [0.10, 0.24, 0.08, 1] : (tr.kind % 3 === 1 ? [0.20, 0.26, 0.08, 1] : [0.14, 0.27, 0.09, 1]))
          : theme.trees === 'airy' ? (isBirch ? [0.26, 0.42, 0.13, 1] : [0.16, 0.36, 0.11, 1])
            : theme.trees === 'sparse' ? [0.19, 0.27, 0.11, 1]
              : (tr.kind % 2 === 0 ? [0.13, 0.29, 0.10, 1] : [0.18, 0.31, 0.10, 1]);
        const shade = [lb[0] * 0.76, lb[1] * 0.80, lb[2] * 0.84, 1];
        const sunlit = [Math.min(1, lb[0] * 1.32), Math.min(1, lb[1] * 1.28), Math.min(1, lb[2] * 0.96), 1];
        const rm = h * 0.24;
        pb.ellipsoid(rot( h * 0.16, h * 0.53,  h * 0.08), [rm * 0.92, rm * 0.58, rm * 0.86], 4, 7, shade, 8, 0, 0.87);
        pb.ellipsoid(rot(-h * 0.16, h * 0.51,  h * 0.10), [rm * 0.88, rm * 0.56, rm * 0.82], 4, 7, shade, 8, 0, 0.87);
        pb.ellipsoid(rot( h * 0.01, h * 0.55, -h * 0.15), [rm * 0.85, rm * 0.60, rm * 0.88], 4, 7, lb, 8, 0, 0.86);
        pb.ellipsoid(rot(0, h * 0.66, 0), [rm * 1.05, rm * 0.72, rm * 0.96], 5, 8, lb, 8, 0, 0.85);
        pb.ellipsoid(rot( h * 0.12, h * 0.74, -h * 0.06), [rm * 0.74, rm * 0.56, rm * 0.70], 4, 6, sunlit, 8, 0, 0.83);
        pb.ellipsoid(rot(-h * 0.10, h * 0.77,  h * 0.08), [rm * 0.68, rm * 0.52, rm * 0.66], 4, 6, sunlit, 8, 0, 0.83);
      }
    }

    // 6. Starting Lights Gantry
    const sp0 = track.points[0];
    const gL = [sp0.x - sp0.rx * (hw + 1.2), sp0.y, sp0.z - sp0.rz * (hw + 1.2)];
    const gR = [sp0.x + sp0.rx * (hw + 1.2), sp0.y, sp0.z + sp0.rz * (hw + 1.2)];
    const steel = [0.20, 0.22, 0.24, 1];
    gb.tube([gL[0], gL[1] - 0.4, gL[2]], [gL[0], gL[1] + 6.2, gL[2]], 0.24, 0.22, 8, steel, 4, 0.75, 0.42);
    gb.tube([gR[0], gR[1] - 0.4, gR[2]], [gR[0], gR[1] + 6.2, gR[2]], 0.24, 0.22, 8, steel, 4, 0.75, 0.42);
    gb.tube([gL[0], gL[1] + 5.9, gL[2]], [gR[0], gR[1] + 5.9, gR[2]], 0.30, 0.30, 8, steel, 4, 0.75, 0.42);
    const gantryLamps = [];
    for (let k = 0; k < 5; k++) {
      const u = 0.28 + 0.44 * (k / 4);
      gantryLamps.push([gL[0] + (gR[0] - gL[0]) * u, gL[1] + 5.5, gL[2] + (gR[2] - gL[2]) * u]);
    }

    // 7. Practice-only Racing Line ribbons (slim 20% width: hwLine = 0.092 m -> ~18 cm!)
    const mkLine = pts => {
      const lb = new MeshBuilder();
      for (let i = 0; i < pts.length; i++) {
        const p0 = pts[i], p1 = pts[(i + 1) % pts.length];
        const a = [p0.x, p0.y + 0.06, p0.z], b1 = [p1.x, p1.y + 0.06, p1.z];
        const dx1 = b1[0] - a[0], dz1 = b1[2] - a[2];
        const len = Math.hypot(dx1, dz1);
        if (len < 0.05 || len > 30) continue;
        const rn = [dz1 / len, 0, -dx1 / len];
        const col = p0.zone === 'brake' ? [0.95, 0.18, 0.16, 0.78]
          : p0.zone === 'lift' ? [0.96, 0.74, 0.14, 0.68]
            : [0.18, 0.90, 0.36, 0.62];
        const hwl = 0.092;
        lb.quad(
          [a[0] - rn[0] * hwl, a[1], a[2] - rn[2] * hwl],
          [b1[0] - rn[0] * hwl, b1[1], b1[2] - rn[2] * hwl],
          [b1[0] + rn[0] * hwl, b1[1], b1[2] + rn[2] * hwl],
          [a[0] + rn[0] * hwl, a[1], a[2] + rn[2] * hwl],
          col, 10
        );
        if (p0.brakeMarker) {
          lb.quad(
            [a[0] - rn[0] * 1.35, a[1], a[2] - rn[2] * 1.35],
            [a[0] - rn[0] * 1.35 + dx1 * 0.18, a[1], a[2] - rn[2] * 1.35 + dz1 * 0.18],
            [a[0] + rn[0] * 1.35 + dx1 * 0.18, a[1], a[2] + rn[2] * 1.35 + dz1 * 0.18],
            [a[0] + rn[0] * 1.35, a[1], a[2] + rn[2] * 1.35],
            [1, 0.95, 0.80, 0.90], 10
          );
        }
      }
      return lb.upload(gl);
    };

    return {
      road: rb.upload(gl),
      props: pb.upload(gl),
      gantry: gb.upload(gl),
      gantryLamps,
      lineSafe: mkLine(racingLine.conservative),
      lineFast: mkLine(racingLine.optimised),
    };
  }

  class WebGLRenderer {
    constructor(canvas) {
      this.canvas = canvas;
      const gl = canvas.getContext('webgl2', { antialias: true, alpha: false, preserveDrawingBuffer: false });
      if (!gl) throw new Error('WebGL2 is required to run F1 GP 65 in the browser.');
      this.gl = gl;
      this.skyProg = compileProgram(gl, SKY_VERT, SKY_FRAG);
      this.pbrProg = compileProgram(gl, PBR_VERT, PBR_FRAG);
      this.mirProg = compileProgram(gl, MIRROR_VERT, MIRROR_FRAG);
      this.dashProg = compileProgram(gl, DASH_VERT, DASH_FRAG);
      this.dashTex = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, this.dashTex);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.bindTexture(gl.TEXTURE_2D, null);
      this.dashTexLoc = gl.getUniformLocation(this.dashProg, 'uTex');
      this.skyVao = gl.createVertexArray();
      this.car = buildLotus33Meshes(gl);
      this.trackCache = new Map();

      // Uniform locations
      this.su = {};
      ['uCamFwd', 'uCamRight', 'uCamUp', 'uSunDir', 'uSunCol', 'uSkyZenith', 'uSkyMid', 'uSkyHorizon', 'uCloudLit', 'uCloudShade', 'uAspect', 'uTanHalf', 'uCloudCover', 'uTime']
        .forEach(k => this.su[k] = gl.getUniformLocation(this.skyProg, k));
      this.pu = {};
      ['uViewProj', 'uModel', 'uTint', 'uStripeColor', 'uCamPos', 'uSunDir', 'uSunCol', 'uFogCol', 'uHaze', 'uCrash', 'uEmissive']
        .forEach(k => this.pu[k] = gl.getUniformLocation(this.pbrProg, k));
      this.mu = {
        uViewProj: gl.getUniformLocation(this.mirProg, 'uViewProj'),
        uModel: gl.getUniformLocation(this.mirProg, 'uModel'),
        uTex: gl.getUniformLocation(this.mirProg, 'uTex'),
      };

      // Live rear-view mirror FBOs (256x256 each)
      this.mirrorLeft = this.makeFBO(256);
      this.mirrorRight = this.makeFBO(256);
    }

    makeFBO(sz) {
      const gl = this.gl;
      const fb = gl.createFramebuffer();
      gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
      const tex = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, tex);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, sz, sz, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
      const rb = gl.createRenderbuffer();
      gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
      gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT24, sz, sz);
      gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, rb);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      return { fb, tex, size: sz };
    }

    ensureTrack(track, racingLine) {
      let tm = this.trackCache.get(track.id);
      if (!tm) {
        const theme = THEMES[track.id] || THEMES.Silverstone65;
        tm = { theme, ...buildTrackMeshes(this.gl, track, racingLine, theme) };
        this.trackCache.set(track.id, tm);
      }
      return tm;
    }

    resize() {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const w = Math.max(2, Math.floor(this.canvas.clientWidth * dpr));
      const h = Math.max(2, Math.floor(this.canvas.clientHeight * dpr));
      if (this.canvas.width !== w || this.canvas.height !== h) {
        this.canvas.width = w;
        this.canvas.height = h;
      }
      return { w, h, dpr };
    }

    drawMesh(m, model, tint = [0, 0, 0, 0], stripe = [0, 0, 0, 0], emissive = 0) {
      if (!m) return;
      const gl = this.gl;
      gl.uniformMatrix4fv(this.pu.uModel, false, model);
      gl.uniform4f(this.pu.uTint, tint[0], tint[1], tint[2], tint[3]);
      gl.uniform4f(this.pu.uStripeColor, stripe[0], stripe[1], stripe[2], stripe[3]);
      gl.uniform1f(this.pu.uEmissive, emissive);
      gl.bindVertexArray(m.vao);
      gl.drawArrays(gl.TRIANGLES, 0, m.count);
    }

    drawCar(pos, yaw, pitch, roll, livery, steerAngle, wheelSpin, visualSteer, hideDriver, showWheel) {
      const bm = M4.model(pos, yaw, pitch, roll);
      const bTint = [livery.body[0] / 255, livery.body[1] / 255, livery.body[2] / 255, 1];
      const sCol = [livery.stripe[0] / 255, livery.stripe[1] / 255, livery.stripe[2] / 255, 1];
      this.drawMesh(this.car.bodyPaint, bm, bTint, sCol);
      this.drawMesh(this.car.bodyDetails, bm);
      if (!hideDriver) this.drawMesh(this.car.driver, bm);
      const wDefs = [
        [[-0.68, 0.29, 1.18], true, this.car.wheelFront],
        [[0.68, 0.29, 1.18], true, this.car.wheelFront],
        [[-0.70, 0.315, -1.13], false, this.car.wheelRear],
        [[0.70, 0.315, -1.13], false, this.car.wheelRear],
      ];
      for (const [wp, steers, mesh] of wDefs) {
        let wm = M4.mul(bm, M4.translation(wp[0], wp[1], wp[2]));
        if (steers) wm = M4.mul(wm, M4.rotYaw(steerAngle));
        wm = M4.mul(wm, M4.rotPitch(-wheelSpin));
        this.drawMesh(mesh, wm);
      }
      if (showWheel) {
        let sm = M4.mul(bm, M4.translation(0, 0.565, 0.33));
        sm = M4.mul(sm, M4.rotPitch(-0.22));
        sm = M4.mul(sm, M4.rotRoll(-visualSteer * 1.45));
        this.drawMesh(this.car.steeringWheel, sm);
      }
    }

    renderScenePass(tm, eye, target, fovY, aspect, now, crashAmt, elapsedLights, sim, wheelSpin, isCockpit, isShowroom, includePlayer) {
      const gl = this.gl;
      const th = tm.theme;
      const view = M4.lookAtLH(eye, target);
      const proj = M4.perspectiveLH(fovY, aspect, 0.12, 1600);
      const vp = M4.mul(proj, view);
      const fwd = norm3(sub3(target, eye));
      const right = norm3(cross3([0, 1, 0], fwd));
      const up = cross3(fwd, right);

      // Sky dome
      gl.disable(gl.DEPTH_TEST);
      gl.useProgram(this.skyProg);
      gl.uniform3fv(this.su.uCamFwd, fwd);
      gl.uniform3fv(this.su.uCamRight, right);
      gl.uniform3fv(this.su.uCamUp, up);
      gl.uniform3fv(this.su.uSunDir, th.sunDir);
      gl.uniform3fv(this.su.uSunCol, th.sunColor);
      gl.uniform3fv(this.su.uSkyZenith, th.skyZenith);
      gl.uniform3fv(this.su.uSkyMid, th.skyMid);
      gl.uniform3fv(this.su.uSkyHorizon, th.skyHorizon);
      gl.uniform3fv(this.su.uCloudLit, th.cloudLit);
      gl.uniform3fv(this.su.uCloudShade, th.cloudShade);
      gl.uniform1f(this.su.uAspect, aspect);
      gl.uniform1f(this.su.uTanHalf, Math.tan(fovY * 0.5));
      gl.uniform1f(this.su.uCloudCover, th.cloudCover);
      gl.uniform1f(this.su.uTime, now);
      gl.bindVertexArray(this.skyVao);
      gl.drawArrays(gl.TRIANGLES, 0, 3);

      // Opaque PBR world & cars
      gl.enable(gl.DEPTH_TEST);
      gl.depthMask(true);
      gl.disable(gl.BLEND);
      gl.useProgram(this.pbrProg);
      gl.uniformMatrix4fv(this.pu.uViewProj, false, vp);
      gl.uniform3fv(this.pu.uCamPos, eye);
      gl.uniform3fv(this.pu.uSunDir, th.sunDir);
      gl.uniform3fv(this.pu.uSunCol, th.sunColor);
      gl.uniform3fv(this.pu.uFogCol, th.fogColor);
      gl.uniform1f(this.pu.uHaze, th.hazeDensity);
      gl.uniform1f(this.pu.uCrash, crashAmt);

      const ident = M4.identity();
      this.drawMesh(tm.road, ident);
      this.drawMesh(tm.props, ident);
      this.drawMesh(tm.gantry, ident);
      tm.gantryLamps.forEach((lp, i) => {
        let col = [0.20, 0.14, 0.14, 1], em = 0;
        if (elapsedLights >= 0) {
          if (elapsedLights > 4.2) { col = [1.0, 0.78, 0.12, 1]; em = 2.4; }
          else if (elapsedLights > 1.8 + i * 0.45) { col = [1.0, 0.15, 0.10, 1]; em = 2.8; }
        }
        this.drawMesh(this.car.lampSphere, M4.translation(lp[0], lp[1], lp[2]), col, [0, 0, 0, 0], em);
      });

      const p = sim.player;
      if (isShowroom) {
        const p0 = sim.track.points[sim.track.wrapIndex(5)];
        this.drawCar([p0.x, p0.y, p0.z], Math.atan2(p0.tx, p0.tz), 0, 0, window.F1Core.LIVERIES[0], 0.14, 0, 0, true, true);
      } else {
        if (includePlayer) this.drawCar([p.x, p.y, p.z], p.yaw, p.pitch, p.roll, window.F1Core.LIVERIES[0], p.steerWheelAngle, wheelSpin, p.visualSteerRatio, isCockpit, false);
        for (const r of sim.rivals) {
          if (Math.hypot(r.x - eye[0], r.z - eye[2]) > 420) continue;
          this.drawCar([r.x, r.y, r.z], r.yaw, 0, 0, r.profile.livery, 0, wheelSpin * 0.9, 0, false, false);
        }
      }
      return vp;
    }

    render(sim, now, wheelSpin, dashCanvas = null) {
      const gl = this.gl;
      const { w, h } = this.resize();
      const aspect = w / Math.max(1, h);
      const tm = this.ensureTrack(sim.track, sim.racingLine);
      const p = sim.player;
      const isShowroom = sim.screen === 'title' || sim.screen === 'pits' || sim.screen === 'tracks' || sim.screen === 'grid' || sim.screen === 'results';
      const isCockpit = !isShowroom && sim.cameraMode === 0;
      const elapsedLights = sim.phase === 'startingLights' ? sim.lightsElapsed : -1;
      const crashAmt = p.fenceCrashTimer > 0 ? Math.min(1, p.fenceCrashTimer) : 0;

      // Chassis bump shake shared rigidly between 3D eye, steering wheel & 2D Smiths dash!
      const bumpY = isCockpit ? (Math.sin(now * 39) * 0.011 * p.bumpIntensity + p.impactForce * 0.032) : 0;
      const bumpX = isCockpit ? (Math.cos(now * 31) * 0.008 * p.bumpIntensity + (Math.sin(now * 57) * p.impactForce * 0.025)) : 0;
      sim._chassisBump = { x: bumpX, y: bumpY };

      let eye, target, fovY = 0.64;
      // Bright sunlit showroom height so Silverstone reads clearly behind the car
      if (isShowroom) {
        const p0 = sim.track.points[sim.track.wrapIndex(5)];
        const baseY = Math.atan2(p0.tx, p0.tz);
        const orbitAng = sim.screen === 'pits' ? baseY + Math.PI * 0.56 : baseY + 0.55 + Math.sin(now * 0.25) * 0.14;
        const dist = sim.screen === 'pits' ? 5.9 : 5.4;
        const cy = sim.screen === 'pits' ? 1.55 : 1.38;
        eye = [p0.x + Math.sin(orbitAng) * dist, p0.y + cy, p0.z + Math.cos(orbitAng) * dist];
        target = [p0.x, p0.y + (sim.screen === 'pits' ? 0.30 : 0.36), p0.z];
        fovY = 0.56;
      } else if (isCockpit) {
        // Exact native Metal 3D reclined Lotus 33 cockpit camera (fovY 0.84 -> proper wheel size & wide sightline!)
        const cy = Math.cos(p.yaw), sy = Math.sin(p.yaw);
        const fwd = [sy, 0, cy];
        const rgt = [cy, 0, -sy];
        eye = [p.x - fwd[0] * 0.14 - rgt[0] * (bumpX - p.roll * 0.25), p.y + 0.72 - bumpY, p.z - fwd[2] * 0.14 - rgt[2] * (bumpX - p.roll * 0.25)];
        const pv = p.pitch * 0.72;
        const lookD = norm3([fwd[0] * Math.cos(pv), Math.sin(pv) - 0.012, fwd[2] * Math.cos(pv)]);
        target = add3(eye, scale3(lookD, 25.0));
        fovY = 0.84;
      } else {
        const cy = Math.cos(p.yaw), sy = Math.sin(p.yaw);
        eye = [p.x - sy * 7.6, p.y + 2.55, p.z - cy * 7.6];
        target = [p.x + sy * 2.4, p.y + 0.58, p.z + cy * 2.4];
        fovY = 0.68;
      }
      sim._fovY = fovY;

      // 1. Live rear-view bullet mirror passes (cockpit only!)
      if (isCockpit) {
        const cy = Math.cos(p.yaw), sy = Math.sin(p.yaw);
        const fwd = [sy, 0, cy], rgt = [cy, 0, -sy];
        for (const [fbo, side] of [[this.mirrorLeft, -1], [this.mirrorRight, 1]]) {
          gl.bindFramebuffer(gl.FRAMEBUFFER, fbo.fb);
          gl.viewport(0, 0, fbo.size, fbo.size);
          gl.clearColor(tm.theme.fogColor[0], tm.theme.fogColor[1], tm.theme.fogColor[2], 1);
          gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
          const me = [p.x + rgt[0] * side * 0.39 + fwd[0] * 0.35, p.y + 0.67, p.z + rgt[2] * side * 0.39 + fwd[2] * 0.35];
          const md = norm3([-fwd[0] + rgt[0] * side * 0.14, 0.02, -fwd[2] + rgt[2] * side * 0.14]);
          this.renderScenePass(tm, me, add3(me, scale3(md, 30)), 0.72, 1.0, now, crashAmt, elapsedLights, sim, wheelSpin, false, false, false);
        }
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      }

      // 2. Main viewport pass
      gl.viewport(0, 0, w, h);
      gl.clearColor(tm.theme.fogColor[0], tm.theme.fogColor[1], tm.theme.fogColor[2], 1);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      const vp = this.renderScenePass(tm, eye, target, fovY, aspect, now, crashAmt, elapsedLights, sim, wheelSpin, isCockpit, isShowroom, true);

      // 3. Mirror lenses (cockpit only!)
      if (isCockpit) {
        gl.useProgram(this.mirProg);
        gl.uniformMatrix4fv(this.mu.uViewProj, false, vp);
        gl.uniformMatrix4fv(this.mu.uModel, false, M4.model([p.x, p.y, p.z], p.yaw, p.pitch, p.roll));
        gl.activeTexture(gl.TEXTURE0);
        gl.uniform1i(this.mu.uTex, 0);
        gl.bindTexture(gl.TEXTURE_2D, this.mirrorLeft.tex);
        gl.bindVertexArray(this.car.mirrorLeft.vao);
        gl.drawArrays(gl.TRIANGLES, 0, this.car.mirrorLeft.count);
        gl.bindTexture(gl.TEXTURE_2D, this.mirrorRight.tex);
        gl.bindVertexArray(this.car.mirrorRight.vao);
        gl.drawArrays(gl.TRIANGLES, 0, this.car.mirrorRight.count);
      }

      // 4. Translucent pass: Contact AO shadows + Practice Racing Line ribbon + Perspex windscreen
      gl.useProgram(this.pbrProg);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      gl.depthMask(false);

      const pSeg = sim.track.points[sim.track.wrapIndex(isShowroom ? 5 : p.segmentIndex)];
      const roadYaw = Math.atan2(pSeg.tx, pSeg.tz);
      const sgPos = isShowroom ? [pSeg.x, pSeg.y, pSeg.z] : [p.x, p.y - p.rideHeight, p.z];
      const sgYaw = isShowroom ? roadYaw : p.yaw;
      const sgPitch = isShowroom ? 0 : Math.atan(pSeg.slope) * Math.cos(sgYaw - roadYaw);
      this.drawMesh(this.car.contactShadow, M4.model(sgPos, sgYaw, sgPitch, 0));
      if (!isShowroom) {
        for (const r of sim.rivals) {
          if (Math.hypot(r.x - eye[0], r.z - eye[2]) > 140) continue;
          this.drawMesh(this.car.contactShadow, M4.model([r.x, r.y, r.z], r.yaw, 0, 0));
        }
        if (sim.phase === 'practice' && sim.lineMode > 0) {
          const lm = sim.lineMode === 1 ? tm.lineSafe : tm.lineFast;
          this.drawMesh(lm, M4.identity());
        }
      }
      const wsPos = isShowroom ? [pSeg.x, pSeg.y, pSeg.z] : [p.x, p.y, p.z];
      const wsPitch = isShowroom ? 0 : p.pitch, wsRoll = isShowroom ? 0 : p.roll;
      this.drawMesh(this.car.windscreen, M4.model(wsPos, sgYaw, wsPitch, wsRoll));

      gl.depthMask(true);
      gl.disable(gl.BLEND);

      // 4b. Composite 2D Smiths binnacle INSIDE WebGL2 BEFORE the foreground 3D wheel
      //     so the red leather steering wheel always turns cleanly IN FRONT of the dials!
      if (isCockpit && !sim.cleanHUD && dashCanvas) {
        gl.disable(gl.DEPTH_TEST);
        gl.enable(gl.BLEND);
        gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
        gl.depthMask(false);
        gl.useProgram(this.dashProg);
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, this.dashTex);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, dashCanvas);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        gl.uniform1i(this.dashTexLoc, 0);
        gl.bindVertexArray(this.skyVao);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        gl.depthMask(true);
        gl.disable(gl.BLEND);
        gl.enable(gl.DEPTH_TEST);
      }

      // 5. Foreground 3D red-leather steering wheel in cockpit view (depth cleared, IN FRONT of Smiths binnacle!)
      if (isCockpit && !sim.cleanHUD) {
        gl.clear(gl.DEPTH_BUFFER_BIT);
        gl.useProgram(this.pbrProg);
        const bodyM = M4.model([p.x, p.y, p.z], p.yaw, p.pitch, p.roll);
        let swM = M4.mul(bodyM, M4.translation(0, 0.440, 0.28));
        swM = M4.mul(swM, M4.rotPitch(-0.18));
        swM = M4.mul(swM, M4.rotRoll(-p.visualSteerRatio * 1.45));
        swM = M4.mul(swM, M4.scale(1.22, 1.22, 1.0));
        this.drawMesh(this.car.steeringWheel, swM);
      }
    }
  }

  window.F1Renderer = WebGLRenderer;
})();

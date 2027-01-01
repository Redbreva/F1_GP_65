import Foundation

/// Runtime-compiled Metal shading language source for F1 GP 65's real-time 3D PBR renderer.
/// Uses Cook-Torrance microfacet lighting, PCF soft directional shadows, Rayleigh/Mie golden-hour
/// sky dome with layered clouds, procedural surface detail (asphalt aggregate, rubber racing groove,
/// British turf, wood grain, foliage translucency, hay bales), aerial perspective haze, and ACES tone mapping.
enum MetalShaders {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float4 position [[attribute(0)]]; // xyz, w=1
    float4 normal   [[attribute(1)]]; // xyz, w=matID
    float4 color    [[attribute(2)]]; // rgba
    float4 extra    [[attribute(3)]]; // uv.x, uv.y, metallic, roughness
};

struct FrameUniforms {
    float4x4 viewProj;
    float4x4 lightViewProj;
    float4   camPos;     // xyz, w = time
    float4   sunDir;     // xyz (pointing toward sun), w = speedFrac
    float4   sunColor;   // rgb, w = hazeDensity
    float4   fogColor;    // rgb, w = crashAmount
    float4   lightState;  // x = startingLightsElapsed, y = aspect, z = fovTanHalf, w = isCockpit
    float4   camFwd;      // xyz
    float4   camRight;    // xyz
    float4   camUp;       // xyz
    float4   skyZenith;   // rgb, w = cloudCover
    float4   skyMid;      // rgb
    float4   skyHorizon;  // rgb
    float4   cloudLit;    // rgb
    float4   cloudShade;  // rgb
};

struct DrawUniforms {
    float4x4 model;
    float4   tint;        // rgb multiplier (a=1 => override car body paint, a=0 => keep vertex color)
    float4   params;      // x = stripe override flag, y = metallic boost, z = roughness override (<=0 keep), w = emissive
    float4   stripeColor; // rgb = racing stripe/noseband enamel, a>0.5 => analytic per-pixel livery mask on bodyPaint
};

// MARK: - Procedural noise helpers

inline float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

inline float noise2(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1));
    float d = hash21(i + float2(1, 1));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

inline float fbm(float2 p) {
    float v = 0.0, a = 0.5;
    float2x2 rot = float2x2(0.8, 0.6, -0.6, 0.8);
    for (int i = 0; i < 4; ++i) {
        v += a * noise2(p);
        p = rot * p * 2.03 + 17.1;
        a *= 0.5;
    }
    return v;
}

inline float3 acesFilm(float3 x) {
    const float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

// MARK: - Sky Dome (Fullscreen triangle)

struct SkyOut {
    float4 pos [[position]];
    float2 ndc;
};

vertex SkyOut sky_vert(uint vid [[vertex_id]]) {
    float2 verts[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    SkyOut o;
    o.pos = float4(verts[vid], 0.9999, 1.0);
    o.ndc = verts[vid];
    return o;
}

fragment float4 sky_frag(SkyOut in [[stage_in]], constant FrameUniforms &f [[buffer(0)]]) {
    float tanHalf = f.lightState.z;
    float aspect = f.lightState.y;
    float3 dir = normalize(f.camFwd.xyz
                           + f.camRight.xyz * (in.ndc.x * tanHalf * aspect)
                           + f.camUp.xyz    * (in.ndc.y * tanHalf));

    float3 sunD = normalize(f.sunDir.xyz);
    float up = clamp(dir.y, 0.0, 1.0);

    // Per-circuit British sky gradient
    float3 zenith = f.skyZenith.rgb;
    float3 midSky = f.skyMid.rgb;
    float3 horizon = f.skyHorizon.rgb;
    float3 sky = mix(horizon, midSky, pow(up, 0.42));
    sky = mix(sky, zenith, pow(up, 1.35));

    // Warm horizon scatter toward the sun
    float sunDot = max(dot(dir, sunD), 0.0);
    sky += f.sunColor.rgb * 0.22 * pow(sunDot, 5.0) * (1.0 - up * 0.65);
    // Mie halo + solar disc
    sky += f.sunColor.rgb * 0.68 * pow(sunDot, 96.0);
    sky += f.sunColor.rgb * 2.1 * smoothstep(0.9992, 0.99985, sunDot);

    // Soft layered British cumulus/cirrus clouds
    if (dir.y > 0.025) {
        float2 uv = dir.xz / (dir.y + 0.16) * 1.35;
        uv += float2(f.camPos.w * 0.004, f.camPos.w * 0.002);
        float c1 = fbm(uv);
        float c2 = fbm(uv * 2.4 + float2(4.2, -1.7));
        float cloudThreshold = mix(0.60, 0.34, clamp(f.skyZenith.w, 0.0, 1.0));
        float cloud = smoothstep(cloudThreshold, cloudThreshold + 0.32, c1 * 0.72 + c2 * 0.28);
        float horizonFade = smoothstep(0.025, 0.20, dir.y);
        float3 cLit = f.cloudLit.rgb + f.sunColor.rgb * 0.16 * pow(sunDot, 4.0);
        float3 cShade = f.cloudShade.rgb;
        float shadeMix = smoothstep(0.35, 0.80, c2);
        float3 cCol = mix(cLit, cShade, shadeMix * 0.65);
        sky = mix(sky, cCol, cloud * horizonFade * clamp(f.skyZenith.w, 0.2, 0.94));
    }

    // Subtle below-horizon ground haze
    if (dir.y < 0.0) {
        sky = mix(horizon, float3(0.10, 0.16, 0.09), clamp(-dir.y * 5.0, 0.0, 1.0));
    }

    return float4(acesFilm(sky), 1.0);
}

// MARK: - Shadow Map Pass

struct ShadowOut {
    float4 pos [[position]];
};

vertex ShadowOut shadow_vert(
    VertexIn v [[stage_in]],
    constant FrameUniforms &f [[buffer(1)]],
    constant DrawUniforms &d [[buffer(2)]]
) {
    float4 worldPos = d.model * float4(v.position.xyz, 1.0);
    ShadowOut o;
    o.pos = f.lightViewProj * worldPos;
    return o;
}

// MARK: - PBR Main Pass

struct PBROut {
    float4 pos [[position]];
    float3 worldPos;
    float3 worldNormal;
    float3 localPos;
    float4 color;
    float2 uv;
    float  metallic;
    float  roughness;
    float  matID;
    float4 shadowCoord;
};

vertex PBROut pbr_vert(
    VertexIn v [[stage_in]],
    constant FrameUniforms &f [[buffer(1)]],
    constant DrawUniforms &d [[buffer(2)]]
) {
    float4 wp = d.model * float4(v.position.xyz, 1.0);
    // Transform normal using upper 3x3 (uniform/rotation scale)
    float3 wn = normalize((d.model * float4(v.normal.xyz, 0.0)).xyz);

    PBROut o;
    o.pos = f.viewProj * wp;
    o.worldPos = wp.xyz;
    o.worldNormal = wn;
    o.localPos = v.position.xyz;
    o.color = (d.tint.a > 0.5 && v.normal.w > 2.5 && v.normal.w < 3.5)
        ? float4(d.tint.rgb, v.color.a)
        : v.color;
    o.uv = v.extra.xy;
    o.metallic = clamp(v.extra.z + d.params.y, 0.0, 1.0);
    o.roughness = d.params.z > 0.0 ? d.params.z : v.extra.w;
    o.matID = v.normal.w;
    o.shadowCoord = f.lightViewProj * wp;
    return o;
}

inline float sampleShadowPCF(depth2d<float> shadowMap, float4 sc, float NdotL) {
    float3 proj = sc.xyz / max(sc.w, 1e-5);
    float2 uv = float2(proj.x * 0.5 + 0.5, 0.5 - proj.y * 0.5);
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0 || proj.z < 0.0 || proj.z > 1.0) {
        return 1.0;
    }
    constexpr sampler sSamp(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
    float2 texel = float2(1.0 / 2048.0);
    // Tight slope-scaled bias (~2-4cm) eliminates peter-panning gap under tyres while keeping zero acne!
    float bias = max(0.00018, 0.00055 * (1.0 - NdotL));
    float sum = 0.0;
    for (int dy = -1; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            sum += shadowMap.sample_compare(sSamp, uv + float2(dx, dy) * texel * 1.25, proj.z - bias);
        }
    }
    return sum / 9.0;
}

inline float distributionGGX(float NdotH, float rough) {
    float a = rough * rough;
    float a2 = a * a;
    float denom = NdotH * NdotH * (a2 - 1.0) + 1.0;
    return a2 / max(3.14159265 * denom * denom, 1e-5);
}

inline float geometrySmith(float NdotV, float NdotL, float rough) {
    float k = (rough + 1.0) * (rough + 1.0) * 0.125;
    float gv = NdotV / max(NdotV * (1.0 - k) + k, 1e-5);
    float gl = NdotL / max(NdotL * (1.0 - k) + k, 1e-5);
    return gv * gl;
}

fragment float4 pbr_frag(
    PBROut in [[stage_in]],
    constant FrameUniforms &f [[buffer(1)]],
    constant DrawUniforms &d [[buffer(2)]],
    depth2d<float> shadowMap [[texture(0)]]
) {
    float3 N = normalize(in.worldNormal);
    float3 V = normalize(f.camPos.xyz - in.worldPos);
    float3 L = normalize(f.sunDir.xyz);
    float3 H = normalize(V + L);

    float3 albedo = in.color.rgb;
    float metallic = in.metallic;
    float rough = clamp(in.roughness, 0.04, 0.98);
    float alpha = in.color.a;
    int mat = int(in.matID + 0.5);
    float clearcoat = 0.0;
    float sss = 0.0;

    // Procedural high-resolution surface detail per material ID
    if (mat == 1) {
        // TARMAC: track-aligned isotropic asphalt aggregate & subtle natural rubber polish
        float2 tuv = float2(in.uv.x * 6.5, in.uv.y);
        float grain = noise2(tuv * 2.2) * 0.55 + noise2(tuv * 7.8) * 0.45;
        float fine = noise2(tuv * 22.0);
        float u = in.uv.x; // -1 left edge ... +1 right edge
        // Subtle twin wear tracks aligned seamlessly along subdivided track strips
        float wear = exp(-pow((abs(u) - 0.36) * 3.2, 2.0));
        albedo *= (0.90 + 0.20 * grain) * (0.96 + 0.08 * fine);
        albedo *= (1.0 - 0.09 * wear);
        rough = clamp(0.78 - 0.10 * wear + 0.10 * (grain - 0.5), 0.56, 0.94);
        // Subtle dashed white centreline (on straightaway away from start line)
        float dash = step(0.45, fract(in.uv.y * 0.065));
        if (abs(u) < 0.020 && dash > 0.5 && in.uv.y > 14.0) {
            albedo = mix(albedo, float3(0.84, 0.83, 0.76), 0.65);
            rough = 0.68;
        }
        // Crisp edge paint lines
        if (abs(abs(u) - 0.94) < 0.022) {
            albedo = mix(albedo, float3(0.86, 0.84, 0.76), 0.65);
        }
    } else if (mat == 2) {
        // GRASS & VERGE: lush British multi-octave turf + subtle mowing stripes
        float macro = fbm(in.worldPos.xz * 0.025);
        float micro = noise2(in.worldPos.xz * 1.4);
        float stripe = 0.92 + 0.08 * sin(in.worldPos.z * 0.28);
        albedo *= mix(0.72, 1.18, macro) * (0.88 + 0.24 * micro) * stripe;
        rough = clamp(0.88 + 0.08 * (micro - 0.5), 0.78, 0.98);
    } else if (mat == 3) {
        // CAR PAINT: glossy 1965 automotive lacquer + clearcoat
        // Crisp anti-aliased per-pixel racing stripe & rounded noseband cap (matches real 1965 Lotus 33 & AppIcon!)
        if (d.stripeColor.a > 0.5) {
            float lz = in.localPos.z;
            float ly = in.localPos.y;
            float ax = abs(in.localPos.x);
            float dStripe = 1.0;
            // Front parallel centre stripe merging via rounded fillet into vertical noseband cap
            if (lz > 0.51) {
                float onTop = (lz > 0.85 || ly > 0.48) ? 1.0 : 0.0;
                float dCenter = (onTop > 0.5 && ly > 0.30) ? (ax - 0.078) : 1.0;
                // Slightly forward-swept vertical cap (~18 cm back from rolled mouth)
                float zBand = 1.805 + (0.27 - ly) * 0.14;
                float dBand = zBand - lz;
                float k = 0.095;
                float h = clamp(0.5 + 0.5 * (dBand - dCenter) / k, 0.0, 1.0);
                dStripe = (lz > 1.40) ? (mix(dBand, dCenter, h) - k * h * (1.0 - h)) : dCenter;
            } else if (lz < -0.40 && lz > -1.62 && ly > 0.44) {
                // Clean parallel rear engine deck stripe
                dStripe = ax - 0.076;
            }
            float aa = max(fwidth(dStripe), 0.0022);
            float mask = 1.0 - smoothstep(-aa, aa, dStripe);
            albedo = mix(albedo, d.stripeColor.rgb, mask);
        }
        clearcoat = 0.88;
        rough = clamp(rough, 0.14, 0.26);
    } else if (mat == 4) {
        // CHROME / ALLOY / BRASS
        rough = clamp(rough, 0.08, 0.26);
    } else if (mat == 5) {
        // TYRE RUBBER: subtle sidewall grain
        float tg = noise2(in.uv * float2(18.0, 48.0));
        albedo *= (0.85 + 0.30 * tg);
        rough = 0.82;
    } else if (mat == 6) {
        // WALNUT WOOD-RIM WHEEL: warm varnished grain
        float wood = fbm(in.uv * float2(6.0, 24.0));
        albedo = mix(float3(0.18, 0.07, 0.02), float3(0.42, 0.18, 0.055), wood);
        clearcoat = 0.95;
        rough = 0.18;
    } else if (mat == 7) {
        // GRANDSTAND / PIT BRICK & TIMBER
        float wallN = noise2(in.worldPos.xy * 1.8 + in.worldPos.zy * 1.8);
        albedo *= (0.86 + 0.28 * wallN);
        rough = 0.78;
    } else if (mat == 8) {
        // TREE FOLIAGE: dappled sunlit British oak/elm canopies + translucency
        float leaf = fbm(in.worldPos.xy * 0.9 + in.worldPos.z * 0.65);
        albedo *= (0.70 + 0.58 * leaf);
        rough = 0.84;
        sss = 0.38;
    } else if (mat == 9) {
        // HAY BALES / PERIOD BOARDS
        float straw = noise2(in.worldPos.xz * 7.5 + in.worldPos.y * 5.0);
        albedo *= (0.84 + 0.32 * straw);
        rough = 0.88;
    } else if (mat == 10) {
        // RACING LINE RIBBON (translucent glowing tarmac overlay)
        float3 col = albedo * 1.35;
        return float4(acesFilm(col), alpha);
    } else if (mat == 11) {
        // CLEAR 1965 PERSPEX WINDSCREEN: double-sided Fresnel sky glint + crisp glassy sheen
        float ndv = abs(dot(N, V));
        float fres = pow(1.0 - ndv, 2.2);
        float3 Nf = dot(N, V) >= 0.0 ? N : -N;
        float3 R = reflect(-V, Nf);
        float3 envRef = mix(float3(0.45, 0.56, 0.64), float3(0.92, 0.96, 1.0), clamp(R.y * 0.8 + 0.38, 0.0, 1.0));
        float glint = pow(max(dot(R, L), 0.0), 72.0) * 1.45;
        float band = smoothstep(0.60, 0.96, in.uv.y) * 0.14; // faint upper-edge refraction sheen
        float3 glassCol = mix(albedo, envRef, 0.68) + float3(1.0, 0.96, 0.88) * glint;
        float glassAlpha = clamp(alpha + fres * 0.34 + glint * 0.36 + band, 0.0, 0.58);
        return float4(acesFilm(glassCol), glassAlpha);
    } else if (mat == 12) {
        // Soft grounded contact AO shadow beneath chassis & all 4 tyre contact patches
        float2 p = (in.uv - float2(0.5, 0.5)) * 2.0;
        float falloff = smoothstep(1.0, 0.15, length(p));
        return float4(0.01, 0.015, 0.012, alpha * falloff * falloff);
    }

    // Shadow map lookup (soft PCF)
    float NdotL = max(dot(N, L), 0.0);
    float shadow = (mat == 10) ? 1.0 : sampleShadowPCF(shadowMap, in.shadowCoord, NdotL);

    // PBR Cook-Torrance direct sunlight
    float NdotV = max(dot(N, V), 0.001);
    float NdotH = max(dot(N, H), 0.0);
    float VdotH = max(dot(V, H), 0.0);

    float3 F0 = mix(float3(0.04), albedo, metallic);
    float3 F = F0 + (1.0 - F0) * pow(1.0 - VdotH, 5.0);
    float D = distributionGGX(NdotH, rough);
    float G = geometrySmith(NdotV, NdotL, rough);
    float3 spec = (D * G * F) / max(4.0 * NdotV * NdotL, 1e-4);

    float3 kD = (1.0 - F) * (1.0 - metallic);
    float3 direct = (kD * albedo / 3.14159265 + spec) * f.sunColor.rgb * NdotL * shadow;

    // Optional clearcoat glint (Lotus 33 British Racing Green lacquer & walnut wheel!)
    if (clearcoat > 0.0) {
        float ccD = distributionGGX(NdotH, 0.08);
        float ccF = 0.04 + 0.96 * pow(1.0 - VdotH, 5.0);
        float3 R = reflect(-V, N);
        float3 envRef = mix(float3(0.18, 0.22, 0.16), float3(0.55, 0.72, 0.96), clamp(R.y * 0.8 + 0.25, 0.0, 1.0));
        direct += ccD * ccF * 0.35 * clearcoat * f.sunColor.rgb * NdotL * shadow;
        direct += envRef * ccF * clearcoat * 0.55;
    }

    // Metallic mirror-like sky reflection for chrome wishbones, brass trumpets, exhaust pipes
    float3 ambient;
    float hemi = clamp(N.y * 0.5 + 0.5, 0.0, 1.0);
    float3 skyAmb = float3(0.32, 0.44, 0.62);
    float3 gndAmb = float3(0.14, 0.17, 0.11);
    float3 hemiCol = mix(gndAmb, skyAmb, hemi);
    if (metallic > 0.5) {
        float3 R = reflect(-V, N);
        float3 env = mix(float3(0.16, 0.19, 0.14), float3(0.76, 0.84, 0.96), smoothstep(-0.15, 0.65, R.y));
        float sunSpec = pow(max(dot(R, L), 0.0), 42.0) * 1.2 * shadow;
        ambient = albedo * (env * (0.92 - rough * 0.4) + sunSpec) * metallic + hemiCol * albedo * (1.0 - metallic);
    } else {
        ambient = hemiCol * albedo * 0.92;
    }

    // Soft leaf subsurface scatter
    if (sss > 0.0) {
        float backLight = pow(clamp(dot(V, -L), 0.0, 1.0), 3.0);
        direct += albedo * f.sunColor.rgb * backLight * sss * 0.65;
    }

    float3 color = ambient + direct + albedo * d.params.w;

    // Atmospheric distance fog (golden-hour aerial perspective)
    float dist = length(in.worldPos - f.camPos.xyz);
    float fogT = 1.0 - exp(-pow(dist * f.sunColor.w, 1.35));
    color = mix(color, f.fogColor.rgb, clamp(fogT, 0.0, 0.92));

    // Catch-fence crash dust tint
    if (f.fogColor.w > 0.01) {
        color = mix(color, float3(0.38, 0.34, 0.28), f.fogColor.w * 0.45);
    }

    // Subtle filmic vignette
    color = acesFilm(color * 1.12);
    return float4(color, alpha);
}

// MARK: - Live Rear-View Bullet Mirror Lens

struct MirrorOut {
    float4 pos [[position]];
    float2 uv;
};

vertex MirrorOut mirror_vert(
    VertexIn v [[stage_in]],
    constant FrameUniforms &f [[buffer(1)]],
    constant DrawUniforms &d [[buffer(2)]]
) {
    float4 wp = d.model * float4(v.position.xyz, 1.0);
    MirrorOut o;
    o.pos = f.viewProj * wp;
    o.uv = v.extra.xy;
    return o;
}

fragment float4 mirror_frag(MirrorOut in [[stage_in]], texture2d<float> mirrorTex [[texture(0)]]) {
    constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 d = in.uv - float2(0.5, 0.5);
    float r = length(d) * 2.0;
    float3 refl = mirrorTex.sample(s, in.uv).rgb;
    // Crisp flat 1965 silvered glass reflection + razor-thin bezel shadow right at the rim
    float rimShadow = smoothstep(0.91, 1.0, r);
    float sheen = smoothstep(0.0, 0.08, 0.25 - (in.uv.x * 0.55 + in.uv.y * 0.45)) * 0.06;
    float3 col = refl * float3(0.95, 0.98, 1.00) + sheen;
    col = mix(col, float3(0.07, 0.08, 0.09), rimShadow * 0.55);
    return float4(col, 1.0);
}

// MARK: - Fullscreen 2D HUD / Menu Composite

struct HUDOut {
    float4 pos [[position]];
    float2 uv;
};

vertex HUDOut hud_vert(uint vid [[vertex_id]]) {
    float2 verts[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    HUDOut o;
    o.pos = float4(verts[vid], 0.0, 1.0);
    o.uv = float2(verts[vid].x * 0.5 + 0.5, 0.5 - verts[vid].y * 0.5);
    return o;
}

fragment float4 hud_frag(HUDOut in [[stage_in]], texture2d<float> hudTex [[texture(0)]]) {
    constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
    return hudTex.sample(s, in.uv);
}
"""#
}

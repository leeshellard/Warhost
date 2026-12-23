#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4x4 viewProj;
    float4x4 lightViewProj;
    float4x4 invViewProj;
    float4 cameraPos;   // xyz, w = time
    float4 camRight;
    float4 camUp;
    float4 sunDir;      // xyz, w = intensity
    // Every colour below arrives in linear light: the renderer converts them once per frame,
    // so the shaders must not run toLinear() on them again.
    float4 sunColor;
    float4 hemiSky;
    float4 hemiGround;
    float4 fogColor;    // rgb, w = density
    float4 skyTop;
    float4 skyHorizon;
    float4 grassA;
    float4 grassB;
    float4 dirt;
    float4 rock;
    float4 accent;
    float4 team0;
    float4 team1;
    float4 params;      // x = shadow texel, y = map style, z = battle half extent, w = shadow samples per pixel
};

struct MeshVertex { float4 posPart; float4 normalTint; float4 color; float4 pivot; float4 bend; float4 misc; };
struct Instance   { float4 posYaw; float4 anim; float4 extra; float4 motion; };
struct TerrainVertex { float4 position; float4 normal; };
struct ParticleInstance { float4 posSize; float4 color; float4 extra; };

// ---------------------------------------------------------------- helpers

static float3 toLinear(float3 c) { return pow(max(c, 0.0), 2.2); }

static float3 aces(float3 x) {
    x *= 0.62;
    return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i), b = hash21(i + float2(1, 0)), c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static float fbm3(float2 p) {
    float s = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { s += a * vnoise(p); p = p * 2.03 + 17.1; a *= 0.5; }
    return s / 0.9375;
}

static float3 rotX(float3 p, float a) {
    float c = cos(a), s = sin(a);
    return float3(p.x, p.y * c - p.z * s, p.y * s + p.z * c);
}

static float3 rotZ(float3 p, float a) {
    float c = cos(a), s = sin(a);
    return float3(p.x * c - p.y * s, p.x * s + p.y * c, p.z);
}

static float shadowFactor(float4 lp, depth2d<float> sm, sampler ss, float texel, float tapsIn) {
    float3 ndc = lp.xyz / lp.w;
    float2 uv = ndc.xy * float2(0.5, -0.5) + 0.5;
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0 || ndc.z > 1.0) return 1.0;
    float d = ndc.z - 0.0010;
    const float2 taps[12] = {
        float2(-0.326, -0.406), float2(-0.840, -0.074), float2(-0.696, 0.457), float2(-0.203, 0.621),
        float2(0.962, -0.195), float2(0.473, -0.480), float2(0.519, 0.767), float2(0.185, -0.893),
        float2(0.507, 0.064), float2(0.896, 0.412), float2(-0.322, -0.933), float2(-0.792, -0.598) };
    float rot = fract(sin(dot(uv, float2(12.9898, 78.233))) * 43758.5453) * 6.2831;
    float c = cos(rot), s2 = sin(rot);
    int n = clamp(int(tapsIn + 0.5), 1, 12);
    float s = 0.0;
    for (int i = 0; i < n; i++) {
        float2 o = float2(taps[i].x * c - taps[i].y * s2, taps[i].x * s2 + taps[i].y * c);
        s += sm.sample_compare(ss, uv + o * texel * 2.2, d);
    }
    return s / float(n);
}

static float3 applyFog(float3 col, float3 world, constant Uniforms& u) {
    float3 toP = world - u.cameraPos.xyz;
    float dist = length(toP);
    float f = 1.0 - exp(-dist * u.fogColor.w);
    float3 v = toP / max(dist, 0.001);
    float sunAmt = pow(max(dot(v, u.sunDir.xyz), 0.0), 8.0);
    float3 fogCol = u.fogColor.rgb * 1.1 + u.sunColor.rgb * sunAmt * 0.5;
    return mix(col, fogCol, clamp(f, 0.0, 1.0));
}

// Battlefield scar map: R = trampled mud, G = scorch, B = blood (see Scars.swift).
constant float SCAR_HALF = 180.0;
static float3 scarAt(texture2d<float> st, sampler s, float2 xz) {
    float2 uv = (xz + SCAR_HALF) / (2.0 * SCAR_HALF);
    if (any(uv < 0.0) || any(uv > 1.0)) return float3(0.0);
    return st.sample(s, uv, level(0.0)).rgb;
}

static float3 lighting(float3 base, float3 n, float3 world, float shadow, constant Uniforms& u) {
    float ndl = max(dot(n, u.sunDir.xyz), 0.0);
    float3 sun = u.sunColor.rgb * u.sunDir.w * ndl * shadow;
    float3 amb = mix(u.hemiGround.rgb, u.hemiSky.rgb, n.y * 0.5 + 0.5) * 0.55;
    float3 v = normalize(u.cameraPos.xyz - world);
    float rim = pow(1.0 - max(dot(n, v), 0.0), 3.0) * 0.45;
    return base * (sun + amb * (1.0 + rim));
}

// ---------------------------------------------------------------- meshes (units, props, projectiles)

struct MeshOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float3 color;
    float3 local;
    float tint;
    float emissive;
    float team;
    float flash;
    float material;
    float seed;
    float ao;
    float4 lightPos;
};

static void animateVertex(MeshVertex v, Instance inst, thread float3& p, thread float3& n) {
    p = v.posPart.xyz;
    n = v.normalTint.xyz;
    float part = v.posPart.w;
    float walk = inst.anim.x;
    float atk = inst.anim.y;
    float death = inst.anim.z;
    float move = inst.motion.x;
    float seed = inst.motion.y;
    float sw = sin(walk);

    // optional per-soldier pieces (beards, long hair)
    float group = v.misc.y;
    if (group > 0.5) {
        bool show = group < 1.5 ? fract(seed * 7.31) < 0.45 : fract(seed * 3.17) > 0.72;
        if (!show) { p = float3(0.0, p.y, 0.0); n = float3(0, 1, 0); }
    }

    // secondary joints: knees and elbows
    float jt = v.bend.w;
    if (jt > 0.5) {
        float ba = 0.0;
        bool rightSide = (part > 1.5 && part < 2.5) || (part > 2.5 && part < 3.5);
        if (jt < 1.5) {
            float ph = (part < 1.5 || (part > 4.5 && part < 5.5)) ? walk : walk + 3.14159;
            ba = move * (0.12 + max(0.0, sin(ph + 1.4)) * 1.1) + 0.04;
            if (part > 5.5 && part < 6.5) ba = -ba * 0.8;   // a horse's hind legs bend the other way
        } else {
            if (rightSide) {
                ba = -0.7 - 0.15 * sin(walk * 0.5 + seed * 6.0) * (1.0 - move);
                if (atk >= 0.0) ba = mix(-1.5, -0.15, smoothstep(0.2, 0.55, atk));
            } else {
                ba = atk >= 0.0 ? -0.2 : -0.95;
            }
        }
        float3 bp = v.bend.xyz;
        p = bp + rotX(p - bp, ba);
        n = rotX(n, ba);
    }

    float a = 0.0;
    if (part > 0.5) {
        if (part < 1.5)       a = sw * 0.62 * move;
        else if (part < 2.5)  a = -sw * 0.62 * move;
        else if (part < 3.5)  a = atk >= 0.0 ? -0.3 - 2.0 * sin(clamp(atk, 0.0, 1.0) * 3.14159) : -0.28 - sw * 0.14 * move;
        else if (part < 4.5)  a = atk >= 0.0 ? -1.25 : -0.32 + sw * 0.25 * move;
        else if (part < 5.5)  a = sw * 0.55 * move;
        else if (part < 6.5)  a = -sw * 0.55 * move;
        else if (part < 7.5)  a = 0.0;
        else if (part < 8.5)  a = atk >= 0.0 ? -mix(0.25, 1.7, inst.extra.w) * sin(clamp(atk, 0.0, 1.0) * 3.14159) : 0.0;
        float3 pv = v.pivot.xyz;
        if (part < 8.5) {
            p = pv + rotX(p - pv, a);
            n = rotX(n, a);
        } else if (part < 10.5) {
            float flap = sin(walk) * 0.6 + 0.1;
            float w = part < 9.5 ? flap : -flap;
            p = pv + rotZ(p - pv, w);
            n = rotZ(n, w);
        } else {
            float r = walk * 9.0;
            float c = cos(r), s2 = sin(r);
            float3 q = p - pv;
            p = pv + float3(q.x * c + q.z * s2, q.y, -q.x * s2 + q.z * c);
            n = float3(n.x * c + n.z * s2, n.y, -n.x * s2 + n.z * c);
        }
    }
    if (death > 0.0) {
        float fa = death * 1.5;
        p = rotZ(p, fa);
        n = rotZ(n, fa);
        p.y -= death * 0.05;
    } else {
        p.y += abs(sw) * 0.04 * move;
    }
}

static float3 instanceToWorld(float3 p, Instance inst) {
    p *= inst.extra.x;
    if (inst.extra.y != 0.0) p = rotX(p, inst.extra.y);
    float yaw = inst.posYaw.w;
    float c = cos(yaw), s = sin(yaw);
    return float3(p.x * c + p.z * s, p.y, -p.x * s + p.z * c) + inst.posYaw.xyz;
}

static float3 instanceDir(float3 n, Instance inst) {
    if (inst.extra.y != 0.0) n = rotX(n, inst.extra.y);
    float yaw = inst.posYaw.w;
    float c = cos(yaw), s = sin(yaw);
    return float3(n.x * c + n.z * s, n.y, -n.x * s + n.z * c);
}

vertex MeshOut mesh_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                           const device MeshVertex* verts [[buffer(0)]],
                           const device Instance* insts [[buffer(1)]],
                           constant Uniforms& u [[buffer(2)]]) {
    MeshVertex v = verts[vid];
    Instance inst = insts[iid];
    float3 p, n;
    animateVertex(v, inst, p, n);
    float3 wp = instanceToWorld(p, inst);
    MeshOut o;
    o.position = u.viewProj * float4(wp, 1.0);
    o.world = wp;
    o.normal = instanceDir(n, inst);
    o.color = v.color.rgb;
    o.local = v.posPart.xyz;
    o.emissive = v.color.a;
    o.tint = v.normalTint.w;
    o.team = inst.anim.w;
    o.flash = inst.extra.z;
    o.material = v.pivot.w;
    o.seed = inst.motion.y;
    o.ao = v.misc.x;
    o.lightPos = u.lightViewProj * float4(wp, 1.0);
    return o;
}

vertex float4 mesh_shadow_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                 const device MeshVertex* verts [[buffer(0)]],
                                 const device Instance* insts [[buffer(1)]],
                                 constant Uniforms& u [[buffer(2)]]) {
    MeshVertex v = verts[vid];
    Instance inst = insts[iid];
    float3 p, n;
    animateVertex(v, inst, p, n);
    return u.lightViewProj * float4(instanceToWorld(p, inst), 1.0);
}

static float3 hairColor(float s) {
    float k = fract(s * 5.37);
    if (k < 0.28) return float3(0.020, 0.016, 0.014);
    if (k < 0.52) return float3(0.075, 0.040, 0.020);
    if (k < 0.70) return float3(0.150, 0.085, 0.040);
    if (k < 0.82) return float3(0.420, 0.290, 0.130);
    if (k < 0.92) return float3(0.260, 0.070, 0.025);
    return float3(0.300, 0.290, 0.280);
}

fragment float4 mesh_fragment(MeshOut in [[stage_in]], bool front [[front_facing]],
                              constant Uniforms& u [[buffer(0)]],
                              depth2d<float> shadowMap [[texture(0)]],
                              sampler shadowSampler [[sampler(0)]]) {
    float3 n = normalize(in.normal);
    if (!front) n = -n;
    int mat = int(in.material + 0.5);
    float seed = in.seed;
    float3 base = toLinear(in.color);
    if (in.tint > 0.0) {
        // neutral tint = toLinear(float3(0.75, 0.68, 0.55)); the team colours arrive already linear
        float3 tc = in.team < -0.5 ? float3(0.5310493, 0.4280747, 0.2684095) : (in.team < 0.5 ? u.team0.rgb : u.team1.rgb);
        base = mix(base, base * tc * 1.15, in.tint);
    }

    // per-soldier variety
    float rough = 0.85;
    float metal = 0.0;
    float wrap = 0.0;
    if (mat == 1) {            // skin
        float tone = fract(seed * 13.71);
        base = mix(base * 1.05, base * float3(0.42, 0.32, 0.27), tone * tone * 0.9);
        rough = 0.55; wrap = 0.4;
    } else if (mat == 2) {     // metal
        rough = 0.28; metal = 1.0;
        base *= 0.85 + 0.25 * vnoise(in.local.xy * 40.0 + in.local.z * 23.0);
    } else if (mat == 3) {     // cloth
        float weave = 0.9 + 0.1 * vnoise(in.local.xy * 140.0 + in.local.z * 97.0);
        base *= weave * (0.88 + 0.2 * fract(seed * 3.91));
        rough = 0.95; wrap = 0.2;
    } else if (mat == 4) {     // leather
        base *= 0.85 + 0.25 * vnoise(in.local.xz * 60.0 + in.local.y * 31.0);
        rough = 0.5;
    } else if (mat == 5) {     // hair
        float3 hc = hairColor(seed);
        // keep authored dark manes / fur slightly influenced by their own colour
        base = mix(hc, base, 0.25) * (0.8 + 0.4 * vnoise(in.local.xy * 120.0));
        rough = 0.6; wrap = 0.2;
    } else if (mat == 6) {     // wood
        base *= 0.8 + 0.3 * vnoise(float2(in.local.y * 60.0, (in.local.x + in.local.z) * 6.0));
        rough = 0.75;
    }

    float3 L = u.sunDir.xyz;
    float3 V = normalize(u.cameraPos.xyz - in.world);
    float3 H = normalize(V + L);
    float sh = shadowFactor(in.lightPos, shadowMap, shadowSampler, u.params.x, u.params.w);
    float ndl = dot(n, L);
    float diff = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
    float3 sunC = u.sunColor.rgb * u.sunDir.w * sh;
    float ao = in.ao;
    float3 amb = mix(u.hemiGround.rgb, u.hemiSky.rgb, n.y * 0.5 + 0.5) * 0.6 * ao;

    float kd = mix(1.0, 0.25, metal);
    float3 col = base * (sunC * diff * kd * mix(0.75, 1.0, ao) + amb * kd);

    // specular (Blinn-Phong with a Schlick-style fresnel)
    float shininess = exp2(10.0 * (1.0 - rough) + 1.0);
    float nh = max(dot(n, H), 0.0);
    float fres = pow(1.0 - max(dot(V, H), 0.0), 5.0);
    float3 f0 = mix(float3(0.04), base, metal);
    float3 F = f0 + (1.0 - f0) * fres;
    float spec = pow(nh, shininess) * (shininess + 8.0) / 25.0;
    col += F * spec * sunC * max(ndl, 0.0);

    // metals reflect the sky and ground
    if (metal > 0.5) {
        float3 R = reflect(-V, n);
        float3 sky = mix(u.skyHorizon.rgb, u.skyTop.rgb, clamp(R.y, 0.0, 1.0));
        float3 ground = u.hemiGround.rgb * 0.4;
        float3 env = mix(ground, sky, smoothstep(-0.15, 0.1, R.y));
        float fv = pow(1.0 - max(dot(V, n), 0.0), 5.0);
        col += env * (base * 0.7 + fv * 0.5) * ao * 0.9;
    }

    // skin: a little light bleeding through (warm terminator)
    if (mat == 1) col += base * float3(0.35, 0.1, 0.05) * (1.0 - smoothstep(-0.2, 0.3, ndl)) * smoothstep(-0.7, 0.0, ndl) * sunC * 0.25;

    // rim light from the sky
    float rim = pow(1.0 - max(dot(n, V), 0.0), 3.0);
    col += rim * u.hemiSky.rgb * 0.12 * ao;

    col += base * in.emissive * 2.6;
    col = mix(col, float3(2.0, 1.6, 1.4), in.flash * 0.25);
    col = applyFog(col, in.world, u);
    return float4(min(col, float3(30.0)), 1.0);
}

// ---------------------------------------------------------------- terrain

struct TerrainOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float4 lightPos;
};

vertex TerrainOut terrain_vertex(uint vid [[vertex_id]], const device TerrainVertex* verts [[buffer(0)]], constant Uniforms& u [[buffer(2)]]) {
    TerrainVertex v = verts[vid];
    TerrainOut o;
    o.position = u.viewProj * float4(v.position.xyz, 1.0);
    o.world = v.position.xyz;
    o.normal = v.normal.xyz;
    o.lightPos = u.lightViewProj * float4(v.position.xyz, 1.0);
    return o;
}

vertex float4 terrain_shadow_vertex(uint vid [[vertex_id]], const device TerrainVertex* verts [[buffer(0)]], constant Uniforms& u [[buffer(2)]]) {
    return u.lightViewProj * float4(verts[vid].position.xyz, 1.0);
}

fragment float4 terrain_fragment(TerrainOut in [[stage_in]],
                                 constant Uniforms& u [[buffer(0)]],
                                 depth2d<float> shadowMap [[texture(0)]],
                                 texture2d<float> scarTex [[texture(1)]],
                                 sampler shadowSampler [[sampler(0)]],
                                 sampler linearSampler [[sampler(1)]]) {
    float3 n = normalize(in.normal);
    float2 xz = in.world.xz;
    float slope = 1.0 - n.y;
    float n1 = fbm3(xz * 0.025);
    float n2 = fbm3(xz * 0.18 + 31.0);
    float n3 = vnoise(xz * 1.7);
    float n4 = vnoise(xz * 6.0);

    float3 grass = mix(u.grassA.rgb, u.grassB.rgb, smoothstep(0.3, 0.72, n1));
    grass *= 0.86 + 0.22 * n3 + 0.08 * n4;
    float3 col = grass;
    float dirtMask = smoothstep(0.6, 0.72, n1 * 0.7 + n2 * 0.45);
    col = mix(col, u.dirt.rgb * (0.9 + 0.2 * n4), dirtMask);
    col = mix(col, u.accent.rgb, smoothstep(0.72, 0.86, n2) * 0.35);
    float rockMask = smoothstep(0.2, 0.36, slope + (n2 - 0.5) * 0.12);
    float3 rockCol = u.rock.rgb * (0.75 + 0.35 * fbm3(xz * 0.6 + float2(0.0, in.world.y * 0.5)));
    col = mix(col, rockCol, rockMask);

    int style = int(u.params.y + 0.5);
    if (style == 3) {
        // snow sits on flatter ground, rock shows on slopes
        col = mix(col, float3(0.92, 0.95, 1.0), (1.0 - rockMask) * smoothstep(0.35, 0.6, n1 + n3 * 0.2) * 0.5);
    }

    // the battle's marks on the ground
    float3 sc = scarAt(scarTex, linearSampler, xz);
    float breakup = (vnoise(xz * 3.1) - 0.5) * 0.5 + (n4 - 0.5) * 0.3;
    float mud = smoothstep(0.08, 0.55, sc.r + breakup * 0.35);
    // churned ruts: fine streaky noise, darker and wetter than the natural dirt patches
    float ruts = vnoise(xz * float2(9.0, 2.5)) * 0.5 + vnoise(xz * float2(2.5, 9.0)) * 0.5;
    float3 mudCol = u.dirt.rgb * float3(0.42, 0.36, 0.30) * (0.65 + 0.6 * ruts);
    col = mix(col, mudCol, mud * 0.92);
    float scorch = smoothstep(0.06, 0.6, sc.g + breakup * 0.3);
    col = mix(col, float3(0.022, 0.019, 0.017) * (0.7 + 0.6 * n3), scorch * 0.93);
    float blood = smoothstep(0.1, 0.7, sc.b + breakup * 0.3);
    col = mix(col, float3(0.10, 0.008, 0.006) * (0.8 + 0.4 * n4), blood * 0.75);

    float sh = shadowFactor(in.lightPos, shadowMap, shadowSampler, u.params.x, u.params.w);
    float3 lit = lighting(col, n, in.world, sh, u);
    // wet mud and blood catch a little light
    float3 V = normalize(u.cameraPos.xyz - in.world);
    float spec = pow(max(dot(n, normalize(V + u.sunDir.xyz)), 0.0), 40.0);
    lit += u.sunColor.rgb * u.sunDir.w * spec * (mud * 0.08 + blood * 0.15) * sh;
    // embers glow in fresh scorch marks
    lit += float3(1.8, 0.45, 0.08) * smoothstep(0.85, 1.0, sc.g) * smoothstep(0.55, 0.9, vnoise(xz * 2.3 + u.cameraPos.w * 0.4)) * 0.6;

    if (style == 4) {
        // glowing lava cracks in the ash
        float crack = 1.0 - smoothstep(0.0, 0.025, abs(fbm3(xz * 0.03 + 7.0) - 0.5));
        crack *= (1.0 - smoothstep(0.0, 0.1, slope)) * (0.6 + 0.4 * sin(u.cameraPos.w * 1.5 + xz.x * 0.05));
        lit += float3(2.4, 0.6, 0.08) * crack;
    }

    // subtle battlefield boundary
    float edge = max(abs(xz.x), abs(xz.y));
    float line = 1.0 - smoothstep(0.0, 0.6, abs(edge - u.params.z));
    lit = mix(lit, lit * 1.25 + float3(0.04), line * 0.5);

    lit = applyFog(lit, in.world, u);
    return float4(lit, 1.0);
}

// ---------------------------------------------------------------- sky

struct SkyOut {
    float4 position [[position]];
    float2 ndc;
};

vertex SkyOut sky_vertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    SkyOut o;
    o.position = float4(p, 1.0, 1.0);
    o.ndc = p;
    return o;
}

fragment float4 sky_fragment(SkyOut in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
    float4 far = u.invViewProj * float4(in.ndc, 1.0, 1.0);
    float4 near = u.invViewProj * float4(in.ndc, 0.0, 1.0);
    float3 dir = normalize(far.xyz / far.w - near.xyz / near.w);
    float t = dir.y;
    float3 horizon = u.skyHorizon.rgb;
    float3 top = u.skyTop.rgb;
    float3 col = mix(horizon, top, pow(clamp(t, 0.0, 1.0), 0.55));
    if (t < 0.0) col = mix(horizon, u.fogColor.rgb, clamp(-t * 4.0, 0.0, 1.0));

    // clouds
    if (t > 0.0) {
        float2 uv = dir.xz / (t + 0.15) * 1.3 + float2(u.cameraPos.w * 0.006, 0.0);
        float c = fbm3(uv);
        float cloud = smoothstep(0.5, 0.78, c) * smoothstep(0.0, 0.25, t);
        float3 cloudCol = mix(horizon * 1.05, float3(1.0), 0.6) * (0.85 + 0.3 * fbm3(uv * 2.0 + 4.0));
        col = mix(col, cloudCol, cloud * 0.85);
    }

    float sd = max(dot(dir, u.sunDir.xyz), 0.0);
    float3 sunC = u.sunColor.rgb;
    col += sunC * pow(sd, 900.0) * 30.0;
    col += sunC * pow(sd, 12.0) * 0.35;
    return float4(col * 1.6, 0.0);   // alpha 0 marks sky for the light shafts
}

// ---------------------------------------------------------------- particles

struct ParticleOut {
    float4 position [[position]];
    float2 uv;
    float4 color;
    float additive;
    float seed;
    float age;
    float3 world;
};

vertex ParticleOut particle_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                   const device ParticleInstance* parts [[buffer(1)]],
                                   constant Uniforms& u [[buffer(2)]]) {
    const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(1, 1), float2(-1, -1), float2(1, 1), float2(-1, 1) };
    ParticleInstance p = parts[iid];
    float2 c = corners[vid];
    float3 wp = p.posSize.xyz + (u.camRight.xyz * c.x + u.camUp.xyz * c.y) * p.posSize.w;
    ParticleOut o;
    o.position = u.viewProj * float4(wp, 1.0);
    o.uv = c;
    o.color = float4(toLinear(p.color.rgb), p.color.a);   // once per corner instead of once per pixel
    o.additive = p.extra.x;
    o.seed = p.extra.y;
    o.age = p.extra.z;
    o.world = wp;
    return o;
}

fragment float4 particle_fragment(ParticleOut in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
    float d = length(in.uv);
    if (d > 1.0) discard_fragment();
    float soft;
    float3 col = in.color.rgb;   // made linear in the vertex stage
    if (in.additive > 0.5) {
        soft = pow(1.0 - d, 1.6);
        col *= 5.0;
    } else {
        // billowy puff: noisy edge that slowly churns, lit from the sun's side
        float ang = in.seed * 6.2831 + in.age * 0.6;
        float2 ruv = float2(in.uv.x * cos(ang) - in.uv.y * sin(ang), in.uv.x * sin(ang) + in.uv.y * cos(ang));
        float nz = vnoise(ruv * 2.3 + in.seed * 37.0) * 0.6 + vnoise(ruv * 5.1 + in.seed * 11.0) * 0.4;
        soft = 1.0 - smoothstep(0.15, 1.0, d + (nz - 0.5) * 0.6);
        float3 toCam = normalize(u.cameraPos.xyz - in.world);
        float3 nrm = normalize(u.camRight.xyz * in.uv.x + u.camUp.xyz * in.uv.y + toCam * sqrt(max(0.0, 1.0 - d * d)));
        float sunSide = 0.55 + 0.45 * dot(nrm, u.sunDir.xyz);
        float3 amb = u.hemiSky.rgb * 0.55 + u.sunColor.rgb * u.sunDir.w * 0.42 * sunSide;
        col *= amb * (0.85 + 0.3 * nz);
        col = applyFog(col, in.world, u);
    }
    float a = clamp(in.color.a * soft, 0.0, 1.0);
    float3 outc = col;
    // premultiplied: additive particles contribute no coverage
    return float4(outc * a, in.additive > 0.5 ? 0.0 : a);
}

// ---------------------------------------------------------------- grass (generated on the GPU around the camera)

struct GrassParams {
    float4 origin;   // xz = grid origin (snapped), y = spacing, w = grid size
    float4 terrain;  // x = world size, y = heightmap res, z = density, w = style
    float4 tint;     // rgb dry/green blend, w = blade height
};

struct GrassOut {
    float4 position [[position]];
    float3 world;
    float3 color;
    float tipness;
    float4 lightPos;
};

static float sampleHeight(texture2d<float> hm, sampler hs, float2 xz, float size, float res) {
    // manual bilinear: 32-bit float textures are not filterable on every GPU
    float2 f = clamp((xz + size * 0.5) / size * (res - 1.0), float2(0.0), float2(res - 1.001));
    uint2 i = uint2(floor(f));
    float2 t = f - float2(i);
    float a = hm.read(i).r, b = hm.read(i + uint2(1, 0)).r;
    float c = hm.read(i + uint2(0, 1)).r, d = hm.read(i + uint2(1, 1)).r;
    return mix(mix(a, b, t.x), mix(c, d, t.x), t.y);
}

vertex GrassOut grass_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                             constant Uniforms& u [[buffer(2)]],
                             constant GrassParams& g [[buffer(3)]],
                             texture2d<float> hm [[texture(0)]],
                             texture2d<float> scarTex [[texture(1)]],
                             sampler hs [[sampler(0)]]) {
    GrassOut o;
    float gridN = g.origin.w;
    float ix = float(iid % uint(gridN)), iz = float(iid / uint(gridN));
    float2 cellP = g.origin.xz + float2(ix, iz) * g.origin.y;
    float2 cellId = floor(cellP / g.origin.y + 0.5);
    float r1 = hash21(cellId), r2 = hash21(cellId + 17.3), r3 = hash21(cellId + 41.7);
    float2 root = cellP + (float2(r1, r2) - 0.5) * g.origin.y * 1.6;

    float2 toCam = root - u.cameraPos.xz;
    float dist = length(root - g.origin.xz - gridN * g.origin.y * 0.5);
    float radius = gridN * g.origin.y * 0.5;
    float fade = 1.0 - smoothstep(radius * 0.55, radius * 0.95, dist);

    float size = g.terrain.x, res = g.terrain.y;
    float h = sampleHeight(hm, hs, root, size, res);
    float hx = sampleHeight(hm, hs, root + float2(1.5, 0), size, res);
    float hz = sampleHeight(hm, hs, root + float2(0, 1.5), size, res);
    float slope = length(float2(hx - h, hz - h)) / 1.5;
    float patch = fbm3(root * 0.025);
    float clump = vnoise(root * 0.12 + 3.0);
    float keep = step(r3, g.terrain.z * (0.35 + clump)) * (1.0 - smoothstep(0.35, 0.6, slope));
    // dirt patches on the terrain get no grass
    keep *= 1.0 - smoothstep(0.58, 0.68, patch * 0.7 + fbm3(root * 0.18 + 31.0) * 0.45);
    // trampled, burnt and bloodied ground
    float3 sc = scarAt(scarTex, hs, root);
    float flatten = smoothstep(0.04, 0.45, sc.r) ;
    float burnt = smoothstep(0.04, 0.35, sc.g);
    float bladeH = g.tint.w * (0.55 + r2 * 0.8) * fade * keep * (1.0 - flatten * 0.85) * (1.0 - burnt);

    // 3 blades per tuft, 3 verts each
    uint blade = vid / 3, corner = vid % 3;
    float ang = r1 * 6.2831 + float(blade) * 2.094;
    float2 dir = float2(cos(ang), sin(ang));
    float2 side = float2(-dir.y, dir.x) * 0.022 * (0.7 + r3);
    float3 p;
    float tip = 0.0;
    float t = u.cameraPos.w;
    float2 wind = float2(sin(t * 1.7 + root.x * 0.15 + root.y * 0.07), cos(t * 1.3 + root.y * 0.12)) * 0.22
                + float2(sin(t * 4.1 + root.x * 0.9), 0) * 0.05;
    if (corner == 0) p = float3(root.x - side.x, h, root.y - side.y);
    else if (corner == 1) p = float3(root.x + side.x, h, root.y + side.y);
    else {
        float2 lean = dir * 0.18 * bladeH + wind * bladeH;
        p = float3(root.x + lean.x, h + bladeH, root.y + lean.y);
        tip = 1.0;
    }
    o.position = u.viewProj * float4(p, 1.0);
    o.world = p;
    float3 green = mix(u.grassA.rgb, u.grassB.rgb, smoothstep(0.3, 0.72, patch));
    green = mix(green, g.tint.rgb, 0.25 + 0.3 * r2);
    o.color = green * (0.8 + r3 * 0.4);
    o.color = mix(o.color, o.color * float3(0.55, 0.5, 0.35), flatten * 0.6);       // crushed, browner
    o.color = mix(o.color, float3(0.12, 0.01, 0.008), smoothstep(0.1, 0.7, sc.b) * 0.6);
    o.tipness = tip;
    o.lightPos = u.lightViewProj * float4(p, 1.0);
    return o;
}

fragment float4 grass_fragment(GrassOut in [[stage_in]],
                               constant Uniforms& u [[buffer(0)]],
                               depth2d<float> shadowMap [[texture(0)]],
                               sampler shadowSampler [[sampler(0)]]) {
    float sh = shadowFactor(in.lightPos, shadowMap, shadowSampler, u.params.x, u.params.w);
    float3 base = in.color * mix(0.55, 1.15, in.tipness);
    float3 sun = u.sunColor.rgb * u.sunDir.w * (0.55 + 0.25 * in.tipness) * sh;
    float3 amb = u.hemiSky.rgb * 0.5;
    float3 col = base * (sun + amb);
    // light shining through blade tips
    float3 v = normalize(in.world - u.cameraPos.xyz);
    col += base * u.sunColor.rgb * pow(max(dot(v, u.sunDir.xyz), 0.0), 4.0) * in.tipness * 0.8 * sh;
    col = applyFog(col, in.world, u);
    return float4(min(col, float3(8.0)), 1.0);
}

// ---------------------------------------------------------------- post processing

struct FSOut {
    float4 position [[position]];
    float2 uv;
};

vertex FSOut fullscreen_vertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FSOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

// 13-tap downsample (Call of Duty: AW style)
static float3 downsample13(texture2d<float> src, sampler s, float2 uv, float2 texel) {
    float3 a = src.sample(s, uv + texel * float2(-2, -2)).rgb;
    float3 b = src.sample(s, uv + texel * float2( 0, -2)).rgb;
    float3 c = src.sample(s, uv + texel * float2( 2, -2)).rgb;
    float3 d = src.sample(s, uv + texel * float2(-2,  0)).rgb;
    float3 e = src.sample(s, uv).rgb;
    float3 f = src.sample(s, uv + texel * float2( 2,  0)).rgb;
    float3 g = src.sample(s, uv + texel * float2(-2,  2)).rgb;
    float3 h = src.sample(s, uv + texel * float2( 0,  2)).rgb;
    float3 i = src.sample(s, uv + texel * float2( 2,  2)).rgb;
    float3 j = src.sample(s, uv + texel * float2(-1, -1)).rgb;
    float3 k = src.sample(s, uv + texel * float2( 1, -1)).rgb;
    float3 l = src.sample(s, uv + texel * float2(-1,  1)).rgb;
    float3 m = src.sample(s, uv + texel * float2( 1,  1)).rgb;
    return e * 0.125 + (a + c + g + i) * 0.03125 + (b + d + f + h) * 0.0625 + (j + k + l + m) * 0.125;
}

fragment float4 bloom_prefilter(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]], sampler s [[sampler(0)]], constant float4& p [[buffer(0)]]) {
    float3 c = downsample13(src, s, in.uv, p.xy);
    if (any(isnan(c)) || any(isinf(c))) c = float3(0.0);
    c = min(c, float3(40.0));
    float br = max(max(c.r, c.g), c.b);
    float threshold = p.z, knee = threshold * 0.5;
    float soft = clamp(br - threshold + knee, 0.0, 2.0 * knee);
    soft = soft * soft / (4.0 * knee + 1e-4);
    float contrib = max(soft, br - threshold) / max(br, 1e-4);
    return float4(min(c * contrib, float3(60.0)), 1.0);
}

fragment float4 bloom_down(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]], sampler s [[sampler(0)]], constant float4& p [[buffer(0)]]) {
    return float4(downsample13(src, s, in.uv, p.xy), 1.0);
}

fragment float4 bloom_up(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]], sampler s [[sampler(0)]], constant float4& p [[buffer(0)]]) {
    float2 t = p.xy;
    float3 c = src.sample(s, in.uv + t * float2(-1, -1)).rgb
             + src.sample(s, in.uv + t * float2( 0, -1)).rgb * 2.0
             + src.sample(s, in.uv + t * float2( 1, -1)).rgb
             + src.sample(s, in.uv + t * float2(-1,  0)).rgb * 2.0
             + src.sample(s, in.uv).rgb * 4.0
             + src.sample(s, in.uv + t * float2( 1,  0)).rgb * 2.0
             + src.sample(s, in.uv + t * float2(-1,  1)).rgb
             + src.sample(s, in.uv + t * float2( 0,  1)).rgb * 2.0
             + src.sample(s, in.uv + t * float2( 1,  1)).rgb;
    return float4(c / 16.0, 1.0);
}

// Light shafts: march from each pixel towards the sun on screen, collecting bright sky
// (alpha 0 in the scene) — soldiers, trees and smoke in between cast the dark streaks.
fragment float4 shafts_fragment(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]], sampler s [[sampler(0)]],
                                constant float4& p [[buffer(0)]]) {
    int n = int(p.z);
    if (n <= 0 || p.w <= 0.0) return float4(0.0);
    float2 delta = (p.xy - in.uv) / float(n);
    float2 uv = in.uv;
    float decay = 1.0;
    float3 acc = float3(0.0);
    float jitter = fract(sin(dot(in.uv, float2(12.9898, 78.233))) * 43758.5453);
    uv += delta * jitter * 0.35;
    for (int i = 0; i < n; i++) {
        uv += delta;
        float4 c = src.sample(s, uv);
        acc += min(c.rgb, float3(6.0)) * (1.0 - c.a) * decay;
        decay *= 0.955;
    }
    // stronger close to the sun
    float near = exp(-length(p.xy - in.uv) * 2.4);
    return float4(acc / float(n) * p.w * near, 1.0);
}

fragment float4 composite_fragment(FSOut in [[stage_in]],
                                   texture2d<float> hdr [[texture(0)]],
                                   texture2d<float> bloom [[texture(1)]],
                                   texture2d<float> shafts [[texture(2)]],
                                   sampler s [[sampler(0)]],
                                   constant float4& p [[buffer(0)]]) {
    float3 c = hdr.sample(s, in.uv).rgb;
    float3 b = bloom.sample(s, in.uv).rgb;
    float3 r = shafts.sample(s, in.uv).rgb;
    if (any(isnan(c))) c = float3(0.0);
    if (any(isnan(b))) b = float3(0.0);
    if (any(isnan(r))) r = float3(0.0);
    c += b * p.x + r;
    c *= p.y; // exposure
    float3 t = aces(c);
    // colour grade: gentle S-curve contrast, saturation, warm highlights / cool shadows
    float luma = dot(t, float3(0.2126, 0.7152, 0.0722));
    t = mix(float3(luma), t, p.z);
    t = mix(t, t * t * (3.0 - 2.0 * t), 0.35);
    t += float3(0.025, 0.01, -0.02) * smoothstep(0.4, 1.0, luma) + float3(-0.01, 0.0, 0.025) * (1.0 - smoothstep(0.0, 0.35, luma));
    // vignette
    float2 d = in.uv - 0.5;
    t *= 1.0 - dot(d, d) * p.w;
    return float4(clamp(t, 0.0, 1.0), 1.0);
}

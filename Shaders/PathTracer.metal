#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

// ---------------------------------------------------------------- shared types
struct Vtx {
    packed_float3 p;
    packed_float3 n;
    packed_float2 uv;
};
struct InstInfo {
    uint vofs, iofs, mat, tint;
    float seed;
    uint mask;
    uint pad0, pad1;
    float4 r0, r1, r2;
}; // rows of the 3x4 transform
struct Cam {
    float4 eye, right, up, fwd; // right/up are scaled by tan(fov/2)
    float4 sun;                 // xyz direction to the sun, w = angular radius
    float4 sunE;                // rgb irradiance, w = sky scale
    float4 gobo;                // x,y = distance range where canopy shadows become baked, z = 1 if no runtime canopy
    uint2 size;
    uint2 tileOfs;
    uint sample, maxDepth, mode, seed;
    float4 skyZen, skyHor, ground; // sky colours; skyZen.w = cloudiness
    float4 fog;
};

// ---------------------------------------------------------------- sampling
static uint hashu(uint x) {
    x = x * 747796405u + 2891336453u;
    x = ((x >> ((x >> 28) + 4u)) ^ x) * 277803737u;
    return (x >> 22) ^ x;
}
static uint hashc(uint a, uint b) { return hashu(a ^ (hashu(b) + 0x9e3779b9u + (a << 6) + (a >> 2))); }
static uint lk(uint x, uint s) {
    x += s;
    x ^= x * 0x6c50b47cu;
    x ^= x * 0xb82f1e52u;
    x ^= x * 0xc7afe638u;
    x ^= x * 0x8d22f6e6u;
    return x;
}
static uint owen(uint x, uint s) { return reverse_bits(lk(reverse_bits(x), s)); }
static uint sobol1(uint n) {
    uint v = 1u << 31, r = 0;
    for (; n; n >>= 1, v ^= v >> 1)
        if (n & 1) r ^= v;
    return r;
}
struct Smp {
    uint idx, seed, dim;
    float2 next2() {
        uint s = hashc(seed, dim++);
        uint i = owen(idx, s);
        uint a = owen(reverse_bits(i), hashc(s, 1u)), b = owen(sobol1(i), hashc(s, 2u));
        return float2(a >> 8, b >> 8) * (1.0 / 16777216.0);
    }
    float next1() { return next2().x; }
};

// ---------------------------------------------------------------- noise
static float3 hash33(int3 p) {
    uint h = hashu(uint(p.x) + hashu(uint(p.y) + hashu(uint(p.z))));
    uint h2 = hashu(h), h3 = hashu(h2);
    return float3(h >> 8, h2 >> 8, h3 >> 8) * (1.0 / 16777216.0);
}
static float hash13(int3 p) { return float(hashu(uint(p.x) + hashu(uint(p.y) + hashu(uint(p.z)))) >> 8) * (1.0 / 16777216.0); }
static float gdot(int3 c, float3 f) {
    uint h = hashu(uint(c.x) + hashu(uint(c.y) + hashu(uint(c.z)))) & 15u;
    float a = h < 8u ? f.x : f.y, b = h < 4u ? f.y : ((h == 12u || h == 14u) ? f.x : f.z);
    return ((h & 1u) ? -a : a) + ((h & 2u) ? -b : b);
}
static float noise(float3 p) {
    float3 fl = floor(p), f = p - fl;
    int3 i = int3(fl);
    float3 u = f * f * f * (f * (f * 6 - 15) + 10);
#define G(x, y, z) gdot(i + int3(x, y, z), f - float3(x, y, z))
    return mix(mix(mix(G(0, 0, 0), G(1, 0, 0), u.x), mix(G(0, 1, 0), G(1, 1, 0), u.x), u.y),
        mix(mix(G(0, 0, 1), G(1, 0, 1), u.x), mix(G(0, 1, 1), G(1, 1, 1), u.x), u.y), u.z);
#undef G
}
static float fbm(float3 p, int oct) {
    float a = 0.5, s = 0;
    for (int k = 0; k < oct; k++) {
        s += a * noise(p);
        p = p * 2.03 + float3(17.3, 9.1, 5.7);
        a *= 0.5;
    }
    return s;
}
// Cellular noise: x = distance to closest cell, y = second closest, z = random id of the closest cell.
static float3 cell(float3 p) {
    int3 i = int3(floor(p));
    float3 f = p - float3(i);
    float d1 = 9, d2 = 9;
    int3 id = i;
    for (int z = -1; z <= 1; z++)
        for (int y = -1; y <= 1; y++)
            for (int x = -1; x <= 1; x++) {
                int3 c = int3(x, y, z);
                float3 r = float3(c) + hash33(i + c) - f;
                float d = dot(r, r);
                if (d < d1) {
                    d2 = d1;
                    d1 = d;
                    id = i + c;
                } else if (d < d2)
                    d2 = d;
            }
    return float3(sqrt(d1), sqrt(d2), hash13(id + int3(71, 13, 37)));
}

// ---------------------------------------------------------------- surfaces
struct Surf {
    float3 alb, trn, emi, n;
    float rough, f0;
};

#define BUMP(FN, P, N, EPS, AMT)                                                                                                 \
    ({                                                                                                                           \
        float3 _p = (P);                                                                                                         \
        float _e = (EPS);                                                                                                        \
        float _h0 = FN(_p), _hx = FN(_p + float3(_e, 0, 0)), _hy = FN(_p + float3(0, _e, 0)), _hz = FN(_p + float3(0, 0, _e));   \
        float3 _g = float3(_hx - _h0, _hy - _h0, _hz - _h0) / _e;                                                                \
        _g -= (N) * dot(_g, (N));                                                                                                \
        normalize((N) - _g * (AMT));                                                                                             \
    })

static float stoneH(float3 p) { return fbm(p * 60, 5) * 0.0060 + fbm(p * 420, 3) * 0.0011; }
static float rockH(float3 p) { return fbm(p * 26, 6) * 0.016 + abs(noise(p * float3(40, 90, 40))) * 0.0025; }
static float soilH(float3 p) { return fbm(p * 90, 5) * 0.007; }
static float woodH(float3 p) {
    return noise(float3(p.x * 3.0, p.y * 90, p.z * 260)) * 0.0012 + noise(float3(p.x * 9, p.y * 300, p.z * 900)) * 0.0003;
}
static float barkH(float3 p) {
    return (abs(noise(float3(p.x * 34, p.y * 7, p.z * 34))) + 0.5 * abs(noise(float3(p.x * 90, p.y * 22, p.z * 90)))) * 0.012;
}

// Lichen rosettes: returns coverage (x) and a random id (y).
static float2 lichen(float3 p, float scale, float density) {
    float3 q = p * scale + 0.35 * float3(noise(p * scale * 3), noise(p * scale * 3 + 9), noise(p * scale * 3 + 21));
    float3 c = cell(q);
    float rad = 0.22 + 0.30 * fract(c.z * 17.7);
    float on = step(1 - density, fract(c.z * 7.31));
    float edge = smoothstep(rad, rad - 0.10, c.x + 0.10 * noise(p * scale * 11));
    return float2(on * edge, c.z);
}

static Surf granite(float3 p, float3 wp, float3 n, float seed, float3 tint, float wet) {
    Surf s;
    s.trn = 0;
    s.emi = 0;
    float3 q = p + seed * 13.7;
    float3 c = cell(q * 330 + 0.5 * noise(q * 500));
    float3 c2 = cell(q * 760);
    float t = c.z;
    float3 feld = mix(float3(0.50, 0.47, 0.43), float3(0.60, 0.58, 0.55), fract(t * 9.3));
    float3 quartz = float3(0.37, 0.37, 0.37), mica = float3(0.045, 0.045, 0.05);
    float3 col = t < 0.50 ? feld : (t < 0.82 ? quartz : mix(mica, quartz, 0.25));
    col = mix(col, c2.z < 0.16 ? mica * 1.6 : col, 0.75);
    float big = fbm(q * 5, 4), mid = fbm(q * 23, 4);
    // Weathering: dark algae film and dirt in low spots, bleached high spots.
    float grime = smoothstep(-0.18, 0.30, big + 0.7 * mid);
    col = mix(col, col * float3(0.42, 0.42, 0.38), grime * 0.75);
    col = mix(col, float3(0.30, 0.30, 0.27), 0.30);
    float2 l1 = lichen(q, 26, 0.33), l2 = lichen(q + 3.1, 58, 0.24);
    float3 lc1 = mix(float3(0.44, 0.47, 0.40), float3(0.55, 0.56, 0.50), l1.y) * (0.85 + 0.35 * noise(q * 800));
    float3 lc2 = l2.y > 0.86 ? float3(0.50, 0.36, 0.10) : float3(0.40, 0.45, 0.33);
    float up = smoothstep(-0.2, 0.6, n.y);
    col = mix(col, lc1, l1.x * 0.70 * up);
    col = mix(col, lc2, l2.x * 0.55 * up);
    float gm = smoothstep(0.10, 0.42, fbm(q * 9 + 4, 5) + 0.25 * mid); // green algae
    col = mix(col, float3(0.13, 0.17, 0.07), gm * 0.45);
    s.alb = col * tint * 0.92;
    s.n = BUMP(stoneH, q, n, 0.0006, 0.75);
    s.rough = 0.72 + 0.2 * noise(q * 90);
    s.f0 = 0.04;
    if (wet > 0) {
        s.alb *= mix(1.0, 0.42, wet);
        s.rough = mix(s.rough, 0.16, wet);
        s.n = normalize(mix(s.n, n, 0.55 * wet));
    }
    return s;
}
static Surf rockSurf(float3 p, float3 wp, float3 n, float seed, float3 tint) {
    Surf s;
    s.trn = 0;
    s.emi = 0;
    float3 q = p + seed * 7.1;
    float strat = noise(float3(q.x * 5, q.y * 34, q.z * 5) + 2 * fbm(q * 7, 3));
    float3 col = mix(float3(0.19, 0.20, 0.19), float3(0.36, 0.35, 0.32), smoothstep(-0.5, 0.6, strat + fbm(q * 14, 5)));
    col = mix(col, float3(0.10, 0.10, 0.09), smoothstep(0.05, 0.45, fbm(q * 6 + 8, 5)) * 0.7);
    float2 l1 = lichen(q, 17, 0.38), l2 = lichen(q + 5, 40, 0.25);
    float up = smoothstep(-0.3, 0.5, n.y);
    col = mix(col, float3(0.47, 0.49, 0.43) * (0.8 + 0.4 * noise(q * 400)), l1.x * 0.75 * up);
    col = mix(col, l2.y > 0.8 ? float3(0.45, 0.33, 0.12) : float3(0.36, 0.41, 0.30), l2.x * 0.6 * up);
    col = mix(col, float3(0.10, 0.14, 0.05), smoothstep(0.0, 0.5, fbm(q * 11, 5) + 0.5 * up - 0.25) * 0.55);
    s.alb = col * tint;
    s.n = BUMP(rockH, q, n, 0.0012, 0.8);
    s.rough = 0.82;
    s.f0 = 0.04;
    return s;
}

static Surf surface(uint mat, float3 wp, float3 op, float3 on, float3 n, float2 uv, float seed, float3 tint, float ta) {
    Surf s;
    s.alb = 0.5;
    s.trn = 0;
    s.emi = 0;
    s.rough = 0.8;
    s.f0 = 0.04;
    s.n = n;
    float patch1 = fbm(float3(wp.x * 2.6, 3.0, wp.z * 2.6), 4), patch2 = fbm(float3(wp.x * 11, 8.0, wp.z * 11), 3);
    switch (mat) {
    case 0: { // soil
        float a = fbm(wp * 40, 5);
        s.alb = mix(float3(0.060, 0.042, 0.026), float3(0.15, 0.108, 0.068), smoothstep(-0.4, 0.5, a));
        s.alb = mix(s.alb, float3(0.07, 0.10, 0.03), smoothstep(-0.1, 0.35, patch1 + 0.5 * a) * 0.7);
        s.n = BUMP(soilH, wp, n, 0.001, 0.9);
        s.rough = 0.95;
        break;
    }
    case 1: { // moss leaf: uv.x = floor(id) + along leaf, uv.y height within the sprig (negative = stem)
        seed = fract(seed + floor(uv.x) * 0.6180340);
        uv.x = fract(uv.x) / 0.98;
        float h = saturate(abs(uv.y)), fresh = smoothstep(-0.35, 0.45, patch1 + 0.55 * patch2 + 0.55 * (seed - 0.5));
        float3 deep = float3(0.045, 0.095, 0.014), green = float3(0.125, 0.225, 0.028), lime = float3(0.30, 0.38, 0.055);
        float3 c = mix(deep, mix(green, lime, fresh), smoothstep(0.15, 1.0, h * 0.8 + 0.35 * uv.x));
        float dry = smoothstep(0.80, 0.97, fract(seed * 7.77) + 0.35 * patch2);
        c = mix(c, float3(0.26, 0.17, 0.055), dry * 0.8);
        c = mix(c, float3(0.17, 0.10, 0.04), (1 - h) * 0.55);
        if (uv.y < 0) c = float3(0.16, 0.085, 0.035);
        c *= tint;
        s.alb = c * 0.62;
        s.trn = c * float3(0.62, 0.68, 0.30);
        s.rough = 0.42;
        s.f0 = 0.035;
        break;
    }
    case 2: s = granite(op, wp, n, seed, tint, 0); break;
    case 22:
        s = granite(op, wp, n, seed, tint, ta > 0.5 ? smoothstep(0.30, 0.72, uv.x + 0.55 * fbm(op * 16 + 3, 4)) : 0.85);
        break; // uv.x = wetness, or evenly wet
    case 3: s = rockSurf(op, wp, n, seed, tint); break;
    case 4: {
        s = granite(op * 1.0, wp, n, seed, float3(0.92, 0.93, 0.90), 0);
        float m = smoothstep(0.02, 0.32, fbm(op * 9 + 2, 5) + 0.45 * n.y - 0.26);
        s.alb = mix(s.alb, float3(0.085, 0.14, 0.025) * (0.7 + 0.8 * noise(op * 300)), m);
        break;
    }
    case 5: { // aged split bamboo; uv.y along the culm (m), uv.x around
        float st = noise(float3(uv.x * 60 + seed * 40, uv.y * 1.6, seed * 9)),
              sp = fbm(float3(uv.x * 9 + seed * 31, uv.y * 14, seed * 5), 4);
        float3 c = mix(float3(0.60, 0.44, 0.235), float3(0.46, 0.375, 0.235), fract(seed * 5.3));
        c = mix(c, float3(0.33, 0.30, 0.245), smoothstep(-0.2, 0.6, fbm(float3(seed * 77, uv.y * 3.1, 0), 3) + 0.12));
        c *= 0.86 + 0.22 * st;
        c = mix(c, c * 0.35, smoothstep(0.12, 0.42, sp) * 0.75);
        float node = abs(fract(uv.y / 0.27 + seed) - 0.5) * 0.27;
        c *= mix(0.45, 1.0, smoothstep(0.0, 0.008, node));
        s.alb = c * tint;
        s.rough = 0.45;
        break;
    }
    case 6: { // living bamboo
        float3 c = mix(float3(0.13, 0.20, 0.045), float3(0.26, 0.30, 0.09), fract(seed * 3.7));
        float node = abs(fract(uv.y / 0.32 + seed) - 0.5) * 0.32;
        c = mix(float3(0.42, 0.44, 0.34), c, smoothstep(0.004, 0.022, node));
        c *= 0.85 + 0.25 * noise(float3(uv.x * 50, uv.y * 2, seed * 9));
        s.alb = c * tint;
        s.rough = 0.32;
        break;
    }
    case 7: {
        float r = 0.5 + 0.5 * sin((uv.x * 6.0 + uv.y * 260));
        s.alb = float3(0.020, 0.016, 0.013) * (0.5 + r);
        s.rough = 0.85;
        break;
    }
    case 8: { // maple leaf: uv = position in leaf space (+4k for leaf k of a spray), tint = leaf colour
        float lk = round(uv.x * 0.25);
        uv.x -= lk * 4;
        seed = fract(seed + lk * 0.6180340);
        if (lk > 0) {
            float v3 = fract(seed * 7.31);
            tint = mix(tint, tint.gbr * float3(0.9, 0.5, 0.6) + float3(0.30, 0.12, 0.0) * tint.r, 0.35 * v3 * v3) *
                   (0.75 + 0.5 * fract(seed * 3.77));
        }
        float r = length(uv), ang = atan2(uv.x, uv.y);
        float v = 1;
        for (int k = -3; k <= 3; k++) {
            float a = float(k) * 0.70;
            float d = abs(sin(ang - a)) * r;
            if (cos(ang - a) > 0) v = min(v, smoothstep(0.0, 0.020, d));
        }
        float side = noise(float3(uv * 60, seed * 40));
        float blot = fbm(float3(uv * 5, seed * 91), 4);
        float3 c = tint * (0.86 + 0.20 * side);
        c = mix(c, c * float3(0.55, 0.42, 0.40), smoothstep(0.12, 0.45, blot) * ta);
        c = mix(c * float3(1.15, 1.25, 1.2) + 0.015, c, v * 0.6 + 0.4);
        float edge = smoothstep(0.55, 1.0, r);
        c = mix(c, c * float3(0.72, 0.55, 0.5), edge * 0.6 * ta);
        s.alb = c * 0.55;
        s.trn = c * 0.62;
        s.rough = 0.38;
        s.f0 = 0.04;
        break;
    }
    case 9: {
        float a = fbm(op * 11, 5);
        s.alb = mix(float3(0.085, 0.070, 0.054), float3(0.25, 0.225, 0.19), smoothstep(-0.4, 0.5, a));
        s.alb = mix(s.alb, float3(0.42, 0.45, 0.38), smoothstep(0.18, 0.40, fbm(op * 6 + 7, 5)) * 0.6);
        s.alb = mix(s.alb, float3(0.075, 0.12, 0.02), smoothstep(0.05, 0.4, fbm(op * 4 + 3, 5) + 0.35 * n.y) * 0.8);
        s.n = BUMP(barkH, op, n, 0.0015, 0.8);
        s.rough = 0.92;
        break;
    }
    case 10: { // shrub leaf; uv.x = floor(id) + along
        seed = fract(seed + floor(uv.x) * 0.6180340);
        float3 c = mix(float3(0.045, 0.095, 0.022), float3(0.12, 0.19, 0.035), fract(seed * 5.17)) * tint;
        c *= mix(1.25, 1.0, smoothstep(0.0, 0.06, abs(uv.y)));
        s.alb = c * 0.75;
        s.trn = c * float3(0.60, 0.75, 0.25);
        s.rough = 0.42;
        s.f0 = 0.040;
        break;
    }
    case 11: { // crushed granite pebble
        float k = fract(seed * 13.13);
        float3 c = k < 0.62 ? mix(float3(0.52, 0.50, 0.46), float3(0.66, 0.64, 0.60), fract(seed * 3.1))
                            : (k < 0.90 ? float3(0.36, 0.355, 0.34) : float3(0.135, 0.13, 0.125));
        float3 cc = cell(op * 700 + seed * 50);
        c = mix(c, cc.z < 0.18 ? float3(0.10) : c * (0.85 + 0.3 * cc.z), 0.6);
        s.alb = c * tint;
        s.n = BUMP(stoneH, op * 1.6 + seed * 3, n, 0.0004, 0.6);
        s.rough = 0.72;
        break;
    }
    case 12:
    case 19: { // wood; object space x along the grain
        float3 q = op + float3(seed * 3.7, seed * 1.3, seed * 9.1);
        float ring = sin(
            (length(q.yz + 0.012 * float2(noise(q * float3(1.5, 9, 9)), noise(q * float3(1.5, 9, 9) + 5)) + float2(0.05, 0.02)) *
                    260 +
                3 * noise(q * float3(1, 4, 4))));
        float grain = noise(float3(q.x * 5, q.y * 240, q.z * 240)), fine = noise(float3(q.x * 22, q.y * 900, q.z * 900));
        float3 c = mix(float3(0.215, 0.125, 0.066), float3(0.34, 0.215, 0.125), 0.5 + 0.35 * ring + 0.25 * grain);
        if (mat == 19) c = mix(float3(0.060, 0.042, 0.030), float3(0.115, 0.082, 0.058), 0.5 + 0.35 * ring + 0.3 * grain);
        c *= 0.92 + 0.16 * fine;
        c = mix(c, float3(0.24, 0.215, 0.185), ta * (0.45 + 0.4 * noise(q * float3(3, 20, 20))));
        s.alb = c * tint;
        s.n = BUMP(woodH, q, n, 0.0006, 0.5);
        s.rough = mat == 19 ? 0.55 : 0.34 + 0.10 * grain;
        break;
    }
    case 13: {
        float a = fbm(wp * 3.5, 5), b = fbm(wp * float3(7, 1.2, 7), 4);
        float3 c = mix(float3(0.72, 0.66, 0.54), float3(0.55, 0.49, 0.38), smoothstep(-0.2, 0.5, a));
        c = mix(c, float3(0.30, 0.29, 0.23), smoothstep(0.05, 0.45, b + 0.3 - wp.y * 0.55) * 0.55);
        s.alb = c * tint;
        s.n = BUMP(soilH, wp * 2.5, n, 0.001, 0.15);
        s.rough = 0.95;
        break;
    }
    case 14: {
        float a = fbm(op * 9 + seed * 11, 4);
        s.alb = mix(float3(0.10, 0.105, 0.115), float3(0.22, 0.225, 0.23), smoothstep(-0.4, 0.5, a)) *
                (0.8 + 0.4 * fract(seed * 7.7));
        s.rough = 0.45;
        s.f0 = 0.05;
        break;
    }
    case 15:
        s.alb = float3(0.80, 0.77, 0.70);
        s.trn = float3(0.25, 0.23, 0.18);
        s.emi = tint * ta;
        s.rough = 0.95;
        break;
    case 17: { // grass blade: uv.x along, uv.y across
        float3 c =
            mix(float3(0.035, 0.080, 0.018), float3(0.11, 0.19, 0.035), saturate(uv.x * 0.9 + 0.3 * (fract(seed * 9.7) - 0.5)));
        c = mix(c, float3(0.36, 0.28, 0.11), smoothstep(0.86, 1.0, fract(seed * 4.3) + 0.15 * uv.x));
        c *= tint * (0.9 + 0.2 * step(0.5, fract(uv.y * 5)));
        s.alb = c * 0.75;
        s.trn = c * float3(0.55, 0.70, 0.22);
        s.rough = 0.30;
        s.f0 = 0.045;
        break;
    }
    case 18: {
        float3 c = mix(float3(0.10, 0.062, 0.034), float3(0.30, 0.20, 0.10), fract(seed * 6.1));
        s.alb = c * tint * (0.8 + 0.3 * noise(op * 900));
        s.trn = c * 0.1;
        s.rough = 0.7;
        break;
    }
    case 20: { // cherry flower; petals use uv from the base, other parts are flagged by uv.x
        if (uv.x > 3) {
            s.alb = mix(float3(0.62, 0.62, 0.34), float3(0.72, 0.46, 0.08), smoothstep(0.7, 1.0, uv.y));
            s.trn = s.alb * 0.3;
            s.rough = 0.7;
            break;
        }
        if (uv.x < -3) {
            s.alb = float3(0.20, 0.105, 0.055);
            s.rough = 0.6;
            break;
        }
        float r = length(uv);
        float3 c = mix(float3(0.86, 0.60, 0.65), float3(0.90, 0.80, 0.80), smoothstep(0.0, 0.7, r)) * tint;
        c *= 0.96 + 0.06 * noise(float3(uv.x * 60, uv.y * 8, seed * 9));
        s.alb = c * 0.62;
        s.trn = c * 0.36;
        s.rough = 0.55;
        break;
    }
    case 21: {
        float3 c =
            mix(float3(0.055, 0.12, 0.020), float3(0.17, 0.27, 0.045), saturate(0.5 * uv.x + 0.6 * fract(seed * 5.5))) * tint;
        s.alb = c * 0.70;
        s.trn = c * float3(0.65, 0.75, 0.25);
        s.rough = 0.42;
        break;
    }
    case 23:
        s.alb = tint * 0.7;
        s.trn = tint * 0.28;
        s.rough = 0.6;
        break;
    default: break;
    }
    return s;
}

// ---------------------------------------------------------------- sky
static float3 skyColor(float3 d, constant Cam& c, bool withSun) {
    if (d.y < 0) return c.ground.rgb * c.sunE.w;
    float h = saturate(d.y);
    float3 col = mix(c.skyHor.rgb, c.skyZen.rgb, pow(h, 0.55));
    float cs = saturate(dot(d, c.sun.xyz));
    float2 q = d.xz / (d.y + 0.22);
    float cl = fbm(float3(q * 1.6, 1.7), 5) + 0.35 * fbm(float3(q * 5.1, 4.2), 4);
    float cov = smoothstep(0.32 - 0.65 * c.skyZen.w, 0.62 - 0.45 * c.skyZen.w, cl + 0.18);
    float3 cloud = mix(float3(0.95, 0.96, 1.0), float3(1.25, 1.18, 1.08), pow(cs, 3.0));
    col = mix(col, cloud, cov * 0.85 * smoothstep(0.0, 0.15, h));
    col += float3(1.0, 0.86, 0.66) * (0.55 * pow(cs, 12.0) + 1.6 * pow(cs, 90.0));
    return col * c.sunE.w;
}

// ---------------------------------------------------------------- BSDF helpers
static void onb(float3 n, thread float3& t, thread float3& b) {
    float s = n.z >= 0 ? 1.0 : -1.0, a = -1 / (s + n.z), k = n.x * n.y * a;
    t = float3(1 + s * n.x * n.x * a, s * k, -s * n.x);
    b = float3(k, s + n.y * n.y * a, -n.y);
}
static float3 cosHemi(float3 n, float2 u) {
    float r = sqrt(u.x), p = 6.2831853 * u.y;
    float3 t, b;
    onb(n, t, b);
    return normalize(t * r * cos(p) + b * r * sin(p) + n * sqrt(max(0.0, 1 - u.x)));
}
static float ggxD(float nh, float a) {
    float a2 = a * a, d = nh * nh * (a2 - 1) + 1;
    return a2 / (M_PI_F * d * d);
}
static float smithV(float nl, float nv, float a) {
    float a2 = a * a;
    return 0.5 / (nl * sqrt(nv * nv * (1 - a2) + a2) + nv * sqrt(nl * nl * (1 - a2) + a2) + 1e-6);
}
static float fres(float f0, float vh) { return f0 + (1 - f0) * pow(1 - saturate(vh), 5.0); }

// Reflected radiance for a directional light with irradiance E (perpendicular), l may be on either side.
static float3 evalLight(thread const Surf& s, float3 ng, float3 v, float3 l) {
    float3 n = s.n;
    float nl = dot(n, l), gl = dot(ng, l);
    if (gl > 0) {
        nl = max(nl, 0.0);
        float nv = max(dot(n, v), 1e-3);
        float3 h = normalize(l + v);
        float a = max(s.rough * s.rough, 0.002), F = fres(s.f0, dot(v, h));
        return (s.alb * (1 - F) / M_PI_F + F * ggxD(saturate(dot(n, h)), a) * smithV(max(nl, 1e-3), nv, a)) * nl;
    }
    return s.trn / M_PI_F * abs(nl);
}

struct Hit {
    bool ok;
    float t;
    float3 p, ng, n, op, on;
    float2 uv;
    uint mat, tint, inst;
    float seed;
};

typedef intersector<triangle_data, instancing> Isect;
static Hit traceRay(float3 o, float3 d, float tmin, float tmax, uint mask, instance_acceleration_structure as,
    const device InstInfo* insts, const device Vtx* vb, const device uint* ib) {
    Isect it;
    it.assume_geometry_type(geometry_type::triangle);
    it.force_opacity(forced_opacity::opaque);
    ray r(o, d, tmin, tmax);
    auto h = it.intersect(r, as, mask);
    Hit H;
    H.ok = h.type != intersection_type::none;
    if (!H.ok) return H;
    const device InstInfo& I = insts[h.instance_id];
    uint k = I.iofs + h.primitive_id * 3;
    const device Vtx& a = vb[I.vofs + ib[k]];
    const device Vtx& b = vb[I.vofs + ib[k + 1]];
    const device Vtx& c = vb[I.vofs + ib[k + 2]];
    float2 bc = h.triangle_barycentric_coord;
    float w0 = 1 - bc.x - bc.y;
    float3 pa = a.p, pb = b.p, pc = c.p;
    H.op = pa * w0 + pb * bc.x + pc * bc.y;
    H.on = normalize(float3(a.n) * w0 + float3(b.n) * bc.x + float3(c.n) * bc.y);
    H.uv = float2(a.uv) * w0 + float2(b.uv) * bc.x + float2(c.uv) * bc.y;
    float3 x = float3(I.r0.x, I.r1.x, I.r2.x), y = float3(I.r0.y, I.r1.y, I.r2.y), z = float3(I.r0.z, I.r1.z, I.r2.z);
    float3x3 cof = float3x3(cross(y, z), cross(z, x), cross(x, y));
    float sgn = dot(x, cross(y, z)) < 0 ? -1.0 : 1.0;
    H.ng = normalize(cof * cross(pb - pa, pc - pa)) * sgn;
    H.n = normalize(cof * H.on) * sgn;
    H.t = h.distance;
    H.p = o + d * H.t;
    H.mat = I.mat;
    H.tint = I.tint;
    H.seed = I.seed;
    H.inst = h.instance_id;
    return H;
}
static bool occluded(float3 o, float3 d, float tmax, uint mask, instance_acceleration_structure as) {
    Isect it;
    it.assume_geometry_type(geometry_type::triangle);
    it.force_opacity(forced_opacity::opaque);
    it.accept_any_intersection(true);
    ray r(o, d, 0.00015, tmax);
    return it.intersect(r, as, mask).type != intersection_type::none;
}
static float4 unpackTint(uint t) { return float4(t & 255, (t >> 8) & 255, (t >> 16) & 255, t >> 24) / 255.0; }
static float3 sunDir(constant Cam& c, float2 u) {
    float3 t, b;
    onb(c.sun.xyz, t, b);
    float r = sqrt(u.x) * c.sun.w, p = 6.2831853 * u.y;
    return normalize(c.sun.xyz + (t * cos(p) + b * sin(p)) * r);
}

// Path from a ray; splits the light into "sun" (direct sun on the first hit, no runtime canopy) and "amb" (everything else).
struct PathOut {
    float3 amb, sun;
    float depth;
    uint mat;
    float3 n;
    float3 alb;
};
static PathOut path(float3 o, float3 d, thread Smp& sm, constant Cam& c, instance_acceleration_structure as,
    const device InstInfo* insts, const device Vtx* vb, const device uint* ib, uint primMask) {
    PathOut R;
    R.amb = 0;
    R.sun = 0;
    R.depth = 1e4;
    R.mat = 255;
    R.n = float3(0);
    R.alb = 0;
    float3 thr = 1;
    float tmin = 0.0001;
    for (uint b = 0; b < c.maxDepth; b++) {
        Hit H = traceRay(o, d, tmin, 200, b == 0 ? primMask : 0xff, as, insts, vb, ib);
        if (!H.ok) {
            float3 sk = skyColor(d, c, false);
            if (b > 0) sk = min(sk, 4.0 * c.sunE.w);
            R.amb += thr * sk;
            break;
        }
        if (H.mat ==
            16) { // still water: exact refraction; what the camera sees reflected in it is added at run time, where the ripples are
            bool down = d.y < 0;
            float3 n = float3(0, down ? 1 : -1, 0);
            float eta = down ? 1 / 1.333 : 1.333, ct = abs(d.y), k = 1 - eta * eta * (1 - ct * ct), F = 1, c2 = sqrt(max(k, 0.0));
            if (k > 0) {
                float rs = (eta * ct - c2) / (eta * ct + c2), rp = (eta * c2 - ct) / (eta * c2 + ct);
                F = 0.5 * (rs * rs + rp * rp);
            }
            if (!down) thr *= exp(-float3(3.2, 1.3, 1.9) * H.t);
            bool mirror = b > 0 && sm.next1() < F;
            if (b == 0) {
                R.depth = H.t;
                R.mat = 16;
                R.n = n;
                thr *= 1 - F;
            }
            d = mirror ? reflect(d, n) : normalize(eta * d + (eta * ct - c2) * n);
            o = H.p + n * (mirror ? 0.0002 : -0.0002);
            tmin = 0.00005;
            continue;
        }
        float3 v = -d;
        if (dot(H.ng, v) < 0) {
            H.ng = -H.ng;
        }
        if (dot(H.n, H.ng) < 0) H.n = -H.n;
        if (dot(H.n, v) < 0.02) H.n = normalize(H.n + v * (0.02 - dot(H.n, v)));
        float4 tint = unpackTint(H.tint);
        Surf s = surface(H.mat, H.p, H.op, H.on, H.n, H.uv, H.seed, tint.rgb, tint.a);
        if (dot(s.n, v) < 0.02) s.n = normalize(s.n + v * (0.02 - dot(s.n, v)));
        if (b == 0) {
            R.depth = H.t;
            R.mat = H.mat;
            R.n = s.n;
            R.alb = s.alb;
        }
        R.amb += thr * s.emi;
        // direct sun
        float3 l = sunDir(c, sm.next2());
        float3 f = evalLight(s, H.ng, v, l);
        float3 off = H.ng * (dot(H.ng, l) > 0 ? 1.0 : -1.0) * 0.00012;
        if (any(f > 0)) {
            if (b == 0) {
                float w = c.gobo.z > 0.5 ? 1.0 : smoothstep(c.gobo.x, c.gobo.y, length(H.p.xz - c.gobo.w * float2(0, 1)));
                bool near = !occluded(H.p + off, l, 60, 0x01, as);
                float vis = near ? 1.0 : 0.0;
                if (near && w > 0) vis = mix(1.0, occluded(H.p + off, l, 60, 0x1e, as) ? 0.0 : 1.0, w);
                R.sun += f * c.sunE.rgb * vis;
            } else if (!occluded(H.p + off, l, 60, 0xdf, as))
                R.amb += min(thr * f * c.sunE.rgb, 6.0);
        }
        // continue
        float nv = saturate(dot(s.n, v));
        float F = fres(s.f0, nv);
        float dl = max3(s.alb.x, s.alb.y, s.alb.z), tl = max3(s.trn.x, s.trn.y, s.trn.z);
        float ps = clamp(F * 1.0 / (F + dl + tl + 1e-4), 0.05, 0.9);
        if (s.rough > 0.75) ps = min(ps, 0.12);
        float pd = (1 - ps) * dl / (dl + tl + 1e-5), pt = 1 - ps - pd;
        float u = sm.next1();
        float2 xi = sm.next2();
        if (u < ps) {
            float a = max(s.rough * s.rough, 0.002);
            float ct = sqrt((1 - xi.x) / (1 + (a * a - 1) * xi.x)), st = sqrt(max(0.0, 1 - ct * ct)), ph = 6.2831853 * xi.y;
            float3 t, bb;
            onb(s.n, t, bb);
            float3 h = normalize(t * st * cos(ph) + bb * st * sin(ph) + s.n * ct);
            float3 l2 = reflect(d, h);
            float nl = dot(s.n, l2);
            if (nl <= 0 || dot(H.ng, l2) <= 0) break;
            float vh = saturate(dot(v, h)), nh = saturate(dot(s.n, h));
            float w = fres(s.f0, vh) * smithV(nl, max(nv, 1e-3), a) * 4 * nl * vh / max(nh, 1e-4);
            thr *= min(w / ps, 4.0);
            d = l2;
            o = H.p + H.ng * 0.00012;
        } else if (u < ps + pd) {
            d = cosHemi(s.n, xi);
            if (dot(d, H.ng) <= 0) d = normalize(d - 2 * dot(d, H.ng) * H.ng);
            thr *= s.alb * (1 - F) / pd;
            o = H.p + H.ng * 0.00012;
        } else {
            if (tl <= 0) break;
            d = cosHemi(-s.n, xi);
            if (dot(d, H.ng) >= 0) d = normalize(d - 2 * dot(d, H.ng) * H.ng);
            thr *= s.trn * (1 - F) / pt;
            o = H.p - H.ng * 0.00012;
        }
        tmin = 0.00005;
        if (b > 2) {
            float q = clamp(max3(thr.x, thr.y, thr.z) * 1.4, 0.05, 1.0);
            if (sm.next1() > q) break;
            thr /= q;
        }
    }
    return R;
}

// ---------------------------------------------------------------- kernels
kernel void renderPlate(uint2 tid [[thread_position_in_grid]], constant Cam& c [[buffer(0)]],
    instance_acceleration_structure as [[buffer(1)]], const device InstInfo* insts [[buffer(2)]],
    const device Vtx* vb [[buffer(3)]], const device uint* ib [[buffer(4)]],
    texture2d<float, access::read_write> amb [[texture(0)]], texture2d<float, access::read_write> sun [[texture(1)]],
    texture2d<float, access::read_write> gbuf [[texture(2)]]) {
    uint2 px = tid + c.tileOfs;
    if (px.x >= c.size.x || px.y >= c.size.y) return;
    if (c.mode > 0 && c.sample >= c.mode && gbuf.read(px).x > c.gobo.w)
        return; // distant parts end up behind the lens blur and need fewer samples
    Smp sm;
    sm.idx = c.sample;
    sm.seed = hashc(px.x + px.y * 65536u, c.seed);
    sm.dim = 0;
    float2 j = sm.next2();
    // Gaussian-ish pixel filter
    float2 g =
        float2(j.x < 0.5 ? sqrt(2 * j.x) - 1 : 1 - sqrt(2 - 2 * j.x), j.y < 0.5 ? sqrt(2 * j.y) - 1 : 1 - sqrt(2 - 2 * j.y)) *
            0.75 +
        0.5;
    if (c.sample == 0) g = 0.5;
    float2 ndc = (float2(px) + g) / float2(c.size) * 2 - 1;
    ndc.y = -ndc.y;
    float3 d = normalize(c.fwd.xyz + c.right.xyz * ndc.x + c.up.xyz * ndc.y);
    PathOut r = path(c.eye.xyz, d, sm, c, as, insts, vb, ib, 0xff);
    if (any(isnan(r.amb)) || any(isinf(r.amb))) r.amb = 0;
    if (any(isnan(r.sun)) || any(isinf(r.sun))) r.sun = 0;
    {
        float m = max(r.amb.r, max(r.amb.g, r.amb.b));
        if (m > 12) r.amb *= 12 / m;
    }
    r.sun = min(r.sun, 40.0);
    float4 A = c.sample == 0 ? float4(0) : amb.read(px), S = c.sample == 0 ? float4(0) : sun.read(px);
    amb.write(A + float4(r.amb, 1), px);
    sun.write(S + float4(r.sun, 1), px);
    if (c.sample == 0) gbuf.write(float4(r.depth * dot(d, normalize(c.fwd.xyz)), float(r.mat), r.n.x, r.n.z), px);
}

// Equirectangular radiance probe (canopy shadows included, direct sun disk excluded).
kernel void renderEnv(uint2 tid0 [[thread_position_in_grid]], constant Cam& c [[buffer(0)]],
    instance_acceleration_structure as [[buffer(1)]], const device InstInfo* insts [[buffer(2)]],
    const device Vtx* vb [[buffer(3)]], const device uint* ib [[buffer(4)]],
    texture2d<float, access::read_write> out [[texture(0)]]) {
    uint2 tid = tid0 + c.tileOfs;
    Smp sm;
    sm.idx = c.sample;
    sm.seed = hashc(tid.x + tid.y * 65536u, 77u);
    sm.dim = 0;
    float2 uv = (float2(tid) + sm.next2()) / float2(c.size);
    float th = uv.y * M_PI_F, ph = (uv.x - 0.5) * 2 * M_PI_F;
    float3 d = float3(sin(th) * sin(ph), cos(th), -sin(th) * cos(ph));
    PathOut r = path(c.eye.xyz, d, sm, c, as, insts, vb, ib, 0xff);
    float3 L = r.amb + r.sun;
    if (any(isnan(L)) || any(isinf(L))) L = 0;
    out.write((c.sample == 0 ? float4(0) : out.read(tid)) + float4(min(L, 25.0), 1), tid);
}
struct GoboP {
    float4 X, Y, org;
    uint n, spp, pad0, pad1;
    float ext;
    float p1, p2, p3;
}; // org = point at texture centre, ext = half size in metres
// Visibility of the sun through each of the four canopy groups, penumbra included.
kernel void bakeGobo(uint2 tid0 [[thread_position_in_grid]], constant Cam& c [[buffer(0)]],
    instance_acceleration_structure as [[buffer(1)]], constant GoboP& g [[buffer(5)]],
    texture2d<float, access::write> out [[texture(0)]]) {
    uint2 tid = tid0 + c.tileOfs;
    float2 q = ((float2(tid) + 0.5) / float(g.n) * 2 - 1) * g.ext;
    float3 o = g.org.xyz + g.X.xyz * q.x + g.Y.xyz * q.y;
    float4 v = 0;
    Smp sm;
    sm.seed = hashc(tid.x + tid.y * 65536u, 5u);
    for (uint k = 0; k < g.spp; k++) {
        sm.idx = k;
        sm.dim = 0;
        float3 l = sunDir(c, sm.next2());
        for (uint m = 0; m < 4; m++) v[m] += occluded(o, l, 60, 2u << m, as) ? 0.0 : 1.0;
    }
    out.write(v / float(g.spp), tid);
}
struct HgtP {
    float4 lo, step;
    uint2 n;
    uint2 pad;
};
// Looks straight down on the walkable area: r = height, g = material.
kernel void heightMap(uint2 tid0 [[thread_position_in_grid]], constant Cam& c [[buffer(0)]], constant HgtP& g [[buffer(5)]],
    instance_acceleration_structure as [[buffer(1)]], const device InstInfo* insts [[buffer(2)]],
    const device Vtx* vb [[buffer(3)]], const device uint* ib [[buffer(4)]], texture2d<float, access::write> out [[texture(0)]]) {
    uint2 tid = tid0 + c.tileOfs;
    float3 o = float3(g.lo.x + (float(tid.x) + 0.5) * g.step.x, g.lo.y, g.lo.z + (float(tid.y) + 0.5) * g.step.x);
    Hit h = traceRay(o, float3(0, -1, 0), 0, 5, 0x21, as, insts, vb, ib);
    out.write(h.ok ? float4(h.p.y, float(h.mat), 0, 0) : float4(-1, 255, 0, 0), tid);
}

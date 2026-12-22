#include <metal_stdlib>
using namespace metal;

// Keep these layouts in sync with GPUTypes.swift (only 16-byte aligned members).
struct Frame {
    float4x4 viewProj, view, shadowVP;
    float4 eye;            // xyz camera, w time
    float4 right, up, fwd; // unit camera axes; right.w / up.w = tan(half fov) x / y
    float4 sunDir;         // xyz to the sun, w = shadow texel size in metres
    float4 sunCol;         // rgb irradiance, w = shadow map resolution
    float4 view2;          // width, height, exposure, aperture
    float4 focus;          // focus distance, max coc, frame index, haze
    float4 wind;           // dir xz, strength, gust
    float4 goboA, goboB;   // canopy projection: origin/scale and layer drift
    float4 misc;           // sun multiplier, sky multiplier, water level, flags
    float4 sh[9];          // ambient radiance coefficients (rgb)
    float4 plate;          // plate aspect fit: scale xy, offset zw
};
struct Bird {
    float4 params;             // fluff, wet, shake, variety (0 white, 1 silver, 2 sakura, 3 cream)
    float4 lids;               // blink right, blink left, throat, ground height (m)
    float4 wingR[4], wingL[4]; // origin.xyz+open, X'.xyz+bend, B.xyz+camber, N.xyz+spare
    float4 tailP;              // spread, roll, spare, head fluff
    float4 center;             // body centre in world space, radius
    float4 occ[8];             // occluder spheres (world xyz, radius)
    float4 shOff;              // ambient tint
};
struct Bone {
    float4 r0, r1, r2;
};

static float hash11(float p) {
    p = fract(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return fract(p);
}
static float hash21(float2 p) {
    float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}
static float vnoise2(float2 p) {
    float2 i = floor(p), f = p - i;
    f = f * f * (3 - 2 * f);
    return mix(mix(hash21(i), hash21(i + float2(1, 0)), f.x), mix(hash21(i + float2(0, 1)), hash21(i + 1), f.x), f.y);
}
static float hash31(float3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return fract((p.x + p.y) * p.z);
}
static float vnoise3(float3 p) {
    float3 i = floor(p), f = p - i;
    f = f * f * (3 - 2 * f);
    return mix(mix(mix(hash31(i), hash31(i + float3(1, 0, 0)), f.x),
                   mix(hash31(i + float3(0, 1, 0)), hash31(i + float3(1, 1, 0)), f.x), f.y),
        mix(mix(hash31(i + float3(0, 0, 1)), hash31(i + float3(1, 0, 1)), f.x),
            mix(hash31(i + float3(0, 1, 1)), hash31(i + 1), f.x), f.y),
        f.z);
}
/// Interleaved gradient noise, good for per-pixel dithering.
static float ign(float2 p) { return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))); }
static float3 srgb2lin(float3 c) { return pow(max(c, 0.0), 2.2); }

/// Irradiance / pi from order-2 spherical harmonics of radiance.
static float3 shIrr(constant float4* c, float3 n) {
    float3 r = c[0].rgb * 0.282095;
    r += (2.0 / 3.0) * 0.488603 * (c[1].rgb * n.y + c[2].rgb * n.z + c[3].rgb * n.x);
    r += 0.25 * (1.092548 * (c[4].rgb * n.x * n.y + c[5].rgb * n.y * n.z + c[7].rgb * n.x * n.z) +
                    0.315392 * c[6].rgb * (3 * n.z * n.z - 1) + 0.546274 * c[8].rgb * (n.x * n.x - n.y * n.y));
    return max(r, 0.0);
}
/// Occlusion of the hemisphere around n by the bird's spheres (smooth ambient shadow).
static float sphereOcc(constant float4* s, int cnt, float3 p, float3 n) {
    float v = 1;
    for (int i = 0; i < cnt; i++) {
        float3 d = s[i].xyz - p;
        float l2 = dot(d, d), l = sqrt(l2), r = s[i].w;
        if (r <= 0) continue;
        float c = dot(n, d) / l;
        float h = saturate(c * 0.75 + 0.25);
        v *= 1 - saturate(r * r / max(l2, r * r)) * h * h * smoothstep(0.85, 1.30, l / r);
    }
    return v;
}
/// Signed circle of confusion radius in pixels of the full-resolution target.
static float cocPx(float z, constant Frame& f) {
    return clamp(f.view2.w * (1 / f.focus.x - 1 / z) * f.view2.y * f.plate.y / (2 * f.up.w) * 0.5, -f.focus.y, f.focus.y);
}

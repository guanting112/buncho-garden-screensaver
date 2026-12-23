// ---------------------------------------------------------------- full-screen helpers
struct FS {
    float4 pos [[position]];
    float2 uv;
};
vertex FS fullVS(uint v [[vertex_id]]) {
    FS o;
    float2 t = float2((v << 1) & 2, v & 2);
    o.pos = float4(t * 2 - 1, 0, 1);
    o.uv = float2(t.x, 1 - t.y);
    return o;
}
constexpr sampler plateS(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler plateN(coord::normalized, address::clamp_to_edge, filter::nearest);
constexpr sampler lodS(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);

/// Screen uv -> plate uv (slow pan and zoom happen in this 2D mapping).
static float2 plateUV(float2 uv, constant Frame& f) {
    float2 n = float2(uv.x * 2 - 1, 1 - uv.y * 2);
    n = (n - f.plate.zw) / f.plate.xy;
    return float2(n.x * 0.5 + 0.5, 0.5 - n.y * 0.5);
}
static float3 plateRay(float2 puv, constant Frame& f) {
    float2 n = float2(puv.x * 2 - 1, 1 - puv.y * 2);
    return f.fwd.xyz + f.right.xyz * n.x * f.right.w + f.up.xyz * n.y * f.up.w;
}
/// Catmull-Rom upsampling keeps the plate crisp when the display is larger than the bake.
static float3 sampleCR(texture2d<float> t, float2 uv) {
    float2 sz = float2(t.get_width(), t.get_height()), p = uv * sz, c = floor(p - 0.5) + 0.5, f = p - c;
    float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f), w2 = f * (0.5 + f * (2.0 - 1.5 * f)),
           w3 = f * f * (-0.5 + 0.5 * f), w12 = w1 + w2, o12 = w2 / w12;
    float2 a = (c - 1) / sz, b = (c + o12) / sz, d = (c + 2) / sz;
    float3 r = 0;
    r += t.sample(plateS, float2(b.x, a.y)).rgb * w12.x * w0.y;
    r += t.sample(plateS, float2(a.x, b.y)).rgb * w0.x * w12.y;
    r += t.sample(plateS, b).rgb * w12.x * w12.y;
    r += t.sample(plateS, float2(d.x, b.y)).rgb * w3.x * w12.y;
    r += t.sample(plateS, float2(b.x, d.y)).rgb * w12.x * w3.y;
    float k = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
    return max(r / k, 0.0);
}
// ---------------------------------------------------------------- relight the baked plate
struct PlateOut {
    float4 c [[color(0)]];
};
fragment float4 plateFS(FS i [[stage_in]], constant Frame& f [[buffer(3)]], constant float4* occ [[buffer(4)]],
    texture2d<float> amb [[texture(0)]], depth2d<float> sm [[texture(1)]], texture2d<float> gobo [[texture(2)]],
    texture2d<float> sun [[texture(3)]], texture2d<float> dep [[texture(4)]], texture2d<float> sway [[texture(5)]],
    texture2d<float> shaft [[texture(6)]], texture2d<float> env [[texture(7)]], texture2d<float> wave [[texture(8)]],
    constant WaterG& w [[buffer(6)]]) {
    float2 uv = plateUV(i.uv, f);
    float t = f.eye.w;
    // distant foliage breathes with the wind
    float sw = sway.sample(plateS, uv).r;
    if (sw > 0.01) {
        float2 q = uv * float2(9, 6);
        float a = vnoise2(q + float2(t * 0.35, t * 0.11)) + 0.5 * vnoise2(q * 2.7 + float2(-t * 0.8, t * 0.5)) - 0.75,
              b = vnoise2(q + float2(5.3 - t * 0.27, t * 0.31)) - 0.5;
        uv += sw * f.wind.z * (0.6 + f.wind.w) * float2(a, b * 0.6) * float2(0.0042, 0.0050);
    }
    float z = f.sh[0].w / max(dep.sample(plateN, uv).r, 1e-4);
    float3 ray = plateRay(uv, f), p = f.eye.xyz + ray * z;
    float3 mirror = 0;
    float4 under = 0; // the part of a bathing bird that is in the water
    bool wet = w.c.w > 0 && abs(p.y - w.c.y) < 0.0035 && length(p.xz - w.c.xz) < w.c.w;
    if (wet) { // the plate shows what lies under the water; ripples bend it, and the reflection comes on top
        p = f.eye.xyz + ray * ((w.c.y - f.eye.y) / ray.y);
        float2 q = p.xz - w.c.xz, s = wave.sample(plateS, q / (2 * (w.c.w + 0.006)) + 0.5).xy;
        s += 0.010 * (float2(vnoise2(q * 70 + t * 0.9), vnoise2(q * 70 + 31 - t * 0.8)) - 0.5);
        s = clamp(s, -0.6, 0.6);
        float3 n = normalize(float3(-s.x, 1, -s.y)), v = normalize(-ray), r = reflect(-v, n);
        r.y = max(r.y, 0.015);
        r = normalize(r);
        float F = 0.02 + 0.98 * pow(1 - saturate(dot(n, v)), 5.0), edge = smoothstep(0.0, 0.0025, w.c.w - length(q));
        mirror = waterMirror(p, r, f, w, occ, env) * F * edge;
        float g = goboAt(p, f, gobo) * f.misc.x;
        mirror += f.sunCol.rgb * g * F * 55 * smoothstep(0.9972, 0.9996, dot(r, f.sunDir.xyz)) * edge;
        under = birdsAlong(p, refract(-v, n, 0.75), f, w, occ, false) * float4(0.50, 0.58, 0.46, 0.8 * edge);
        float3 b = p + float3(-s.x, 0, -s.y) * 0.020 * edge - f.eye.xyz;
        float bz = dot(b, f.fwd.xyz);
        uv = float2(dot(b, f.right.xyz) / (bz * f.right.w) * 0.5 + 0.5, 0.5 - dot(b, f.up.xyz) / (bz * f.up.w) * 0.5);
    }
    float3 A, S;
    if (z < 2.3) {
        A = sampleCR(amb, uv);
        S = sampleCR(sun, uv);
    } else {
        A = amb.sample(plateS, uv).rgb;
        S = sun.sample(plateS, uv).rgb;
    } // the rest is blurred anyway
    float far = smoothstep(f.goboB.x, f.goboB.y, length(p.xz)), g = far < 1 ? mix(goboAt(p, f, gobo), 1.0, far) : 1.0, sh = 1,
          ao = 1;
    int n = int(f.goboB.z);
    if (z < 3.5) {
        float near = 1e9;
        for (int b = 0; b < n; b++) {
            float d = length(p - occ[b * 9 + 8].xyz);
            near = min(near, d);
            if (d < 0.24) ao *= mix(sphereOcc(occ + b * 9, 8, p, float3(0, 1, 0)), 1.0, smoothstep(0.16, 0.24, d));
        }
        if (near < 0.45) sh = sunShadow(p, float3(0, 1, 0), f, sm, i.pos.xy, 0.0012, 0.0016);
    }
    ao = pow(max(ao, 0.0), 1.9);
    if (wet) {
        ao = mix(ao, 1.0, 0.6);
    }
    float3 c = mix(A * f.misc.y * mix(1.0, ao, 0.92) + S * f.misc.x * g * sh, under.rgb, under.a) + mirror;
    float hz = 1 - exp(-max(z - 1.0, 0.0) * f.focus.w);
    c = mix(c, (f.sh[0].rgb * 0.2821 * 0.9 + f.sunCol.rgb * 0.035 * f.misc.x), hz);
    c += shaft.sample(plateS, i.uv).rgb * min(z, 5.0);
    return float4(c, cocPx(z, f));
}

// ---------------------------------------------------------------- light shafts in the morning haze (quarter resolution)
fragment float4 shaftFS(FS i [[stage_in]], constant Frame& f [[buffer(3)]], texture2d<float> gobo [[texture(2)]],
    texture2d<float> dep [[texture(4)]]) {
    float2 uv = plateUV(i.uv, f);
    float z = min(f.sh[0].w / max(dep.sample(plateS, uv).r, 1e-4), 5.0);
    float3 ray = plateRay(uv, f);
    float j = ign(i.pos.xy + f.focus.z * 5.588), s = 0;
    const int N = 12;
    for (int k = 0; k < N; k++) {
        float d = z * (float(k) + j) / float(N);
        float3 p = f.eye.xyz + ray * d;
        s += goboAt(p, f, gobo) * smoothstep(0.15, 0.7, d) *
             (0.75 + 0.5 * vnoise3(p * 3.1 + float3(f.eye.w * 0.05, f.eye.w * 0.02, 0)));
    }
    float cs = dot(normalize(ray), f.sunDir.xyz), hg = 0.25 + 1.6 * pow(saturate(cs * 0.5 + 0.5), 3.0);
    return float4(f.sunCol.rgb * f.misc.x * s / float(N) * hg * 0.0026 * f.sh[1].w, 1);
}

// ---------------------------------------------------------------- depth of field
fragment float4 downFS(
    FS i [[stage_in]], texture2d<float> t [[texture(0)]]) { // keeps the sharpest circle of confusion so focused edges stay clean
    float2 px = 1.0 / float2(t.get_width(), t.get_height());
    float4 a = t.sample(plateS, i.uv + px * float2(-0.5, -0.5)), b = t.sample(plateS, i.uv + px * float2(0.5, -0.5)),
           c = t.sample(plateS, i.uv + px * float2(-0.5, 0.5)), d = t.sample(plateS, i.uv + px * float2(0.5, 0.5));
    float4 w = 1.0 / (1.0 + 0.35 * float4(max3(a.r, a.g, a.b), max3(b.r, b.g, b.b), max3(c.r, c.g, c.b), max3(d.r, d.g, d.b)));
    float3 col = (a.rgb * w.x + b.rgb * w.y + c.rgb * w.z + d.rgb * w.w) / dot(w, 1.0);
    return float4(col, (a.a + b.a + c.a + d.a) * 0.125); // now in half-resolution pixels
}
fragment float4 dofFS(
    FS i [[stage_in]], constant Frame& f [[buffer(3)]], texture2d<float> t [[texture(0)]], texture2d<float> hist [[texture(1)]]) {
    float2 px = 1.0 / float2(t.get_width(), t.get_height());
    float4 c0 = t.sample(plateS, i.uv);
    float r0 = abs(c0.a), R = max(r0, min(f.focus.y * 0.5, r0 * 1.15 + 5.0));
    float rot = ign(i.pos.xy) * 6.2831853 + f.focus.z * 2.3999632, ju = fract(hash21(i.pos.xy + 0.5) + f.focus.z * 0.61803399);
    const int N = 36;
    float3 s = c0.rgb;
    float w = 1;
    float k0 = 1.0 / max(r0 * r0, 0.5);
    w = k0;
    s *= k0;
    for (int k = 0; k < N; k++) {
        float r = sqrt((float(k) + ju) / float(N)) * R, a = float(k) * 2.3999632 + rot;
        float4 v = t.sample(plateS, i.uv + float2(cos(a), sin(a)) * r * px);
        float cs = abs(v.a);
        if (v.a > c0.a) cs = min(cs, max(r0, 0.35) * 1.05); // background never bleeds over a sharper, closer surface
        float cov = saturate(cs - r + 0.75);
        float m = cov / max(cs * cs, 0.5);
        m *= 1 + 0.25 * smoothstep(0.55, 0.95, r / max(cs, 0.5));
        s += v.rgb * m;
        w += m;
    }
    float3 col = s / w;
    if (f.focus.z < 1.5) return float4(col, c0.a); // no valid history yet
    float3 h = min(hist.sample(plateS, i.uv).rgb, 60.0);
    return float4(mix(h, col, mix(0.22, 0.10, saturate(r0 / 6))), c0.a);
}

// ---------------------------------------------------------------- composite, bloom, finishing
fragment float4 compFS(FS i [[stage_in]], constant Frame& f [[buffer(3)]], constant float4* rect [[buffer(5)]],
    texture2d<float> bg [[texture(0)]], texture2d<float> blur [[texture(1)]], texture2d<float> bird [[texture(2)]],
    texture2d<float> bdep [[texture(3)]]) {
    float4 b = bg.sample(plateS, i.uv);
    float3 c = mix(b.rgb, blur.sample(plateS, i.uv).rgb, smoothstep(0.55, 1.9, abs(b.a)));
    // bird layer: scatter-as-gather with each pixel's own circle of confusion
    float4 L = 0;
    float2 sz = f.view2.xy;
    float R = -1;
    for (int k = 0; k < 4; k++)
        if (rect[k].z > rect[k].x && all(i.pos.xy > rect[k].xy) && all(i.pos.xy < rect[k].zw)) R = max(R, rect[4][k]);
    if (R >= 0) {
        if (R < 0.7)
            L = bird.sample(plateS, i.uv);
        else if (bdep.sample(lodS, i.uv, level(log2(R) + 1.5)).g > 0.0005) { // skip empty neighbourhoods
            int N = clamp(int(R * R * 0.9) + 8, 9, 34);
            float rot = ign(i.pos.xy) * 6.2831853;
            float2 px = 1 / sz, d0 = bdep.sample(plateS, i.uv).rg;
            bool in = d0.y > 0.01;
            float4 sharp = bird.sample(plateS, i.uv);
            float c0 = in ? max(abs(cocPx(d0.x / d0.y, f)), 0.6) : 0,
                  w0 = in ? float(N) / (3.14 * (R + 0.5) * (R + 0.5)) / (c0 * c0) : 0, W = w0 + 1e-5, sum = c0, cnt = in ? 1 : 0;
            float4 s = sharp * w0;
            for (int k = 0; k < N; k++) {
                float r = sqrt((float(k) + 0.5) / float(N)) * (R + 0.5), a = float(k) * 2.3999632 + rot;
                float2 u = i.uv + float2(cos(a), sin(a)) * r * px;
                float2 d = bdep.sample(plateS, u).rg;
                if (d.y < 0.01) {
                    float q = cnt > 0 ? sum / cnt : R * 0.6;
                    W += saturate(q - r + 0.5) / (q * q);
                    continue;
                } // empty: counts as uncovered
                float cs = max(abs(cocPx(d.x / d.y, f)), 0.6), w = saturate(cs - r + 0.5) / (cs * cs);
                sum += cs;
                cnt += 1;
                s += bird.sample(plateS, u) * w;
                W += w;
            }
            L = mix(sharp, s / W, in ? smoothstep(0.6, 1.5, c0) : 1.0);
        }
    }
    c = c * (1 - L.a) + L.rgb;
    return float4(c, 1);
}
fragment float4 bloomDownFS(FS i [[stage_in]], texture2d<float> t [[texture(0)]]) {
    float2 p = 1.0 / float2(t.get_width(), t.get_height());
    float3 s = t.sample(plateS, i.uv + p * float2(-1, -1)).rgb + t.sample(plateS, i.uv + p * float2(1, -1)).rgb +
               t.sample(plateS, i.uv + p * float2(-1, 1)).rgb + t.sample(plateS, i.uv + p).rgb;
    return float4(min(s / 4, 60.0), 1);
}
fragment float4 bloomUpFS(FS i [[stage_in]], texture2d<float> t [[texture(0)]]) {
    float2 p = 1.0 / float2(t.get_width(), t.get_height());
    float3 s = 0;
    for (int y = -1; y <= 1; y++)
        for (int x = -1; x <= 1; x++) s += t.sample(plateS, i.uv + p * float2(x, y)).rgb * float((2 - abs(x)) * (2 - abs(y)));
    return float4(s / 16 * 0.62, 1);
}

static float3 agx(float3 v) {
    const float3x3 m = float3x3(float3(0.842479062253094, 0.0423282422610123, 0.0423756549057051),
        float3(0.0784335999999992, 0.878468636469772, 0.0784336),
        float3(0.0792237451477643, 0.0791661274605434, 0.879142973793104));
    v = m * v;
    v = saturate((log2(max(v, 1e-10)) + 12.47393) / 16.5);
    float3 x2 = v * v, x4 = x2 * x2;
    return 15.5 * x4 * x2 - 40.14 * x4 * v + 31.96 * x4 - 6.868 * x2 * v + 0.4298 * x2 + 0.1191 * v - 0.00232;
}
static float3 agxOut(float3 v) {
    const float3x3 m = float3x3(float3(1.19687900512017, -0.0528968517574562, -0.0529716355144438),
        float3(-0.0980208811401368, 1.15190312990417, -0.0980434501171241),
        float3(-0.0990297440797205, -0.0989611768448433, 1.15107367264116));
    return m * v;
}
fragment float4 finalFS(FS i [[stage_in]], constant Frame& f [[buffer(3)]], constant float4& fade [[buffer(5)]],
    texture2d<float> t [[texture(0)]], texture2d<float> bloom [[texture(1)]]) {
    float2 sz = float2(t.get_width(), t.get_height());
    float3 c = sampleCR(t, i.uv);
    // gentle unsharp mask recovers detail lost to resampling
    float2 p = 1 / sz;
    float3 nb = (t.sample(plateS, i.uv + p * float2(1, 0)).rgb + t.sample(plateS, i.uv - p * float2(1, 0)).rgb +
                    t.sample(plateS, i.uv + p * float2(0, 1)).rgb + t.sample(plateS, i.uv - p * float2(0, 1)).rgb) *
                0.25;
    float3 dl = c - nb;
    c = max(c + clamp(dl * 0.35, -0.12 * nb - 0.01, 0.12 * nb + 0.01), 0.0);
    c = mix(c, bloom.sample(plateS, i.uv).rgb, 0.045);
    float2 q = i.uv - 0.5;
    q.x *= f.view2.x / f.view2.y * 0.62;
    c *= 1 - 0.55 * smoothstep(0.18, 1.05, dot(q, q) * 2.1);
    c *= f.view2.z;
    c = agx(c);
    float lum = dot(c, float3(0.2126, 0.7152, 0.0722));
    c = pow(max(c, 0.0), float3(1.36));
    c = max(c - 0.095, 0.0) / 0.905;
    lum = dot(c, float3(0.2126, 0.7152, 0.0722));
    c = lum + (c - lum) * 1.24;
    c = agxOut(c);
    float g = hash21(i.pos.xy + fract(f.focus.z * 0.6180) * 517) + hash21(i.pos.yx + fract(f.focus.z * 0.7548) * 431) - 1;
    c += g * 0.0105 * (0.35 + 0.65 * (1 - lum));
    c *= fade.x;
    return float4(saturate(c), 1);
}

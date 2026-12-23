// ---------------------------------------------------------------- water in the stone basin: ripples, reflections, drops
struct WaterG {
    float4 c;      // centre x, level, centre z, radius; radius 0 = this view has no water
    float4 rim;    // height of the stone above the water, spout radius, number of birds, their varieties in two bits each
    float4 s0, s1; // axis of the bamboo spout
};
struct WaveP {
    float4 src[16]; // WaterSystem.maxSources
    float4 k;
}; // src: position in texels, push, 1/radius^2; k: wave number, damping, source count, bowl radius in texels

/// One step of the wave equation; the bowl wall reflects.
kernel void waveKS(uint2 id [[thread_position_in_grid]], texture2d<float, access::read> a [[texture(0)]],
    texture2d<float, access::write> b [[texture(1)]], constant WaveP& p [[buffer(0)]]) {
    float2 q = float2(id) + 0.5 - float(a.get_width()) * 0.5;
    float R = p.k.w;
    if (length(q) > R) {
        b.write(float4(0), id);
        return;
    }
    float2 s = a.read(id).xy;
    float l = 0;
    for (int y = -1; y <= 1; y++)
        for (int x = -1; x <= 1; x++) {
            if (x == 0 && y == 0) continue;
            float w = (x == 0 || y == 0) ? 4.0 : 1.0;
            l += w * ((length(q + float2(x, y)) > R ? s.x : a.read(uint2(int2(id) + int2(x, y))).x) - s.x);
        }
    float v = (s.y + l / 6 * p.k.x) * p.k.y;
    for (int i = 0; i < int(p.k.z); i++) {
        float2 d = q - p.src[i].xy;
        v += p.src[i].z * exp(-dot(d, d) * p.src[i].w);
    }
    b.write(float4((s.x + v) * 0.9996, v, 0, 0), id);
}
/// Slopes for shading, in a format that can be filtered.
kernel void waveNormalKS(uint2 id [[thread_position_in_grid]], texture2d<float, access::read> a [[texture(0)]],
    texture2d<float, access::write> o [[texture(1)]], constant float4& k [[buffer(0)]]) {
    int n = a.get_width();
    int2 i = int2(id);
    float R = k.y;
    float2 q = float2(id) + 0.5 - float(n) * 0.5;
    float c = a.read(id).x;
#define HH(dx, dy)                                                                                                               \
    (length(q + float2(dx, dy)) > R || any(i + int2(dx, dy) < 0) || any(i + int2(dx, dy) >= n)                                   \
            ? c                                                                                                                  \
            : a.read(uint2(i + int2(dx, dy))).x)
    o.write(float4((HH(1, 0) - HH(-1, 0)) * k.x, (HH(0, 1) - HH(0, -1)) * k.x, c, 0), id);
#undef HH
}

static float2 envUV(float3 d) { return float2(atan2(d.x, -d.z) / (2 * M_PI_F) + 0.5, acos(clamp(d.y, -1.0, 1.0)) / M_PI_F); }
constant float3 headRefl[4] = {
    float3(0.82, 0.81, 0.79), float3(0.095, 0.10, 0.11), float3(0.018, 0.018, 0.021), float3(0.69, 0.48, 0.32)}; // by variety
constant float3 bodyRefl[4] = {
    float3(0.82, 0.81, 0.79), float3(0.29, 0.30, 0.33), float3(0.24, 0.23, 0.26), float3(0.78, 0.68, 0.57)};
/// The birds as seen from a point on the water along `r`, made of a few balls each: colour, and how much of the view they cover.
static float4 birdsAlong(float3 p, float3 r, constant Frame& f, constant WaterG& w, constant float4* occ, bool feet = true) {
    int nb = int(w.rim.z), bits = int(w.rim.w);
    float best = 1e9, cov = 0;
    float3 col = 0;
    for (int i = 0; i < nb; i++) {
        int kind = (bits >> (2 * i)) & 3;
        for (int j = 0; j < 8; j++) {
            if (!feet && (j == 5 || j == 6)) continue;
            float4 S = occ[i * 9 + j];
            float3 g = S.xyz - p;
            float tt = dot(g, r);
            if (tt < 0) continue;
            float dd = length(g - r * tt), c = smoothstep(1.06, 0.90, dd / S.w);
            if (c <= 0) continue;
            if (c > 0.5 ? tt < best : cov < c) {
                float3 n = normalize((r * tt - g) / S.w - r * sqrt(max(1 - dd * dd / (S.w * S.w), 0.0)));
                float3 alb = j == 7             ? float3(0.70, 0.10, 0.09)
                             : j == 5 || j == 6 ? float3(0.62, 0.26, 0.24)
                             : j == 3 || j == 4 ? headRefl[kind]
                                                : bodyRefl[kind];
                col = alb * (shIrr(f.sh, n) * f.misc.y + f.sunCol.rgb * f.misc.x * saturate(dot(n, f.sunDir.xyz)) / M_PI_F * 0.8);
                if (c > 0.5) best = tt;
            }
            cov = max(cov, c);
        }
    }
    return float4(col, cov);
}
/// What the water mirrors: the surroundings, the wall of the bowl, the spout and the birds.
static float3 waterMirror(float3 p, float3 r, constant Frame& f, constant WaterG& w, constant float4* occ, texture2d<float> env) {
    float3 L = env.sample(envS, envUV(r), level(1.2)).rgb * f.misc.y;
    float hl = max(length(r.xz), 1e-4);
    float2 d = r.xz / hl, q = p.xz - w.c.xz;
    float b = dot(q, d), s = -b + sqrt(max(b * b - dot(q, q) + w.c.w * w.c.w, 0.0)), hy = s * r.y / hl;
    L = mix(shIrr(f.sh, float3(-d.x, 0.3, -d.y)) * float3(0.105, 0.105, 0.100) * f.misc.y, L,
        smoothstep(w.rim.x * 0.75, w.rim.x * 1.15, hy));
    // spout: closest approach of the ray and the axis
    float3 u = w.s1.xyz - w.s0.xyz, o = p - w.s0.xyz;
    float uu = dot(u, u), ur = dot(u, r), a = dot(o, u), e = dot(o, r), den = uu - ur * ur;
    float k = saturate((a - ur * e) / max(den, 1e-6)), t = k * ur - e;
    float3 near = w.s0.xyz + u * k, hit = p + r * t, nn = hit - near;
    float dist = length(nn);
    if (t > 0 && dist < w.rim.y * 1.1) {
        float3 n = normalize(mix(-r, nn / max(dist, 1e-5), 0.7));
        L = mix(shIrr(f.sh, n) * float3(0.40, 0.36, 0.22) * f.misc.y, L, smoothstep(0.92, 1.08, dist / w.rim.y));
    }
    float4 b4 = birdsAlong(p, r, f, w, occ);
    return mix(L, b4.rgb, b4.a);
}

// ---------------------------------------------------------------- drops
struct DropG {
    float4 a, v;
}; // position, radius; velocity, kind (0 falling, 1 hanging, 2 splash)
struct DropV {
    float4 pos [[position]];
    float2 uv;
    float3 wp [[flat]];
    float2 dim [[flat]];
    float kind [[flat]];
    float thin [[flat]]; // light lost by spreading a small or blurred drop over more pixels
};
vertex DropV dropVS(
    uint vid [[vertex_id]], uint iid [[instance_id]], constant DropG* D [[buffer(0)]], constant Frame& f [[buffer(3)]]) {
    const float2 cr[6] = {{-1, -1}, {1, -1}, {1, 1}, {-1, -1}, {1, 1}, {-1, 1}};
    DropG d = D[iid];
    // exposure time stretches fast drops; the many droplets of a splash look better with a shorter one
    float r = d.a.w, sp = length(d.v.xyz), h = r + sp * (d.v.w > 1.5 ? 0.0030 : 0.0045);
    float z = max(dot(d.a.xyz - f.eye.xyz, f.fwd.xyz), 0.05), px = z * 2 * f.up.w / (f.view2.y * f.plate.y), // metres per pixel
        wide = max(abs(cocPx(z, f)), 0.6) * px, r1 = max(r, wide), h1 = max(h, wide);
    float3 ax = sp > 0.05 ? d.v.xyz / sp : float3(0, 1, 0), v = normalize(f.eye.xyz - d.a.xyz), sd = normalize(cross(ax, v)),
           up = normalize(cross(v, sd));
    float2 c = cr[vid] * 1.25;
    DropV o;
    o.wp = d.a.xyz;
    o.uv = c;
    o.dim = float2(r1, h1);
    o.kind = d.v.w;
    o.thin = r * h / (r1 * h1);
    o.pos = f.viewProj * float4(d.a.xyz + sd * c.x * r1 + up * c.y * h1, 1);
    return o;
}
/// Drawn on top of the finished picture, because a splash also flies in front of the birds.
fragment float4 dropFS(DropV i [[stage_in]], float4 dst [[color(0)]], constant Frame& f [[buffer(3)]],
    texture2d<float> birdZ [[texture(3)]], texture2d<float> dep [[texture(4)]], texture2d<float> env [[texture(7)]]) {
    if (plateVis(i.pos.xy, i.wp, f, dep) < 0.5) discard_fragment();
    float2 bz = birdZ.sample(linClamp, i.pos.xy / f.view2.xy).rg; // distance times coverage, coverage
    if (bz.y > 0.5 && bz.x / bz.y < dot(i.wp - f.eye.xyz, f.fwd.xyz)) discard_fragment();
    float2 q = float2(i.uv.x * i.dim.x, i.uv.y * i.dim.y);
    float2 q0 = q;
    float L = i.dim.y - i.dim.x;
    q.y -= clamp(q.y, -L, L);
    float rr = length(q) / i.dim.x;
    if (i.kind > 0.5 && i.kind < 1.5) {
        rr = length(float2(i.uv.x * (1 + 0.35 * saturate(i.uv.y)), i.uv.y));
    }
    bool splash = i.kind > 1.5;
    if (splash) rr = length(float2(q0.x / i.dim.x, q0.y / i.dim.y)); // streaks that taper at both ends
    float a = splash ? smoothstep(1.05, 0.35, rr) * 0.75 : smoothstep(1.05, 0.85, rr);
    if (a <= 0) discard_fragment();
    float3 v = normalize(f.eye.xyz - i.wp), n2 = normalize(float3(q / max(i.dim.x, 1e-5), sqrt(max(1 - rr * rr, 0.0))));
    float3 n = normalize(f.right.xyz * n2.x + f.up.xyz * n2.y - f.fwd.xyz * n2.z), t = refract(-v, n, 0.75), r = reflect(-v, n);
    t = normalize(refract(t, n, 1.33) * 0.0 + float3(t.x, t.y, t.z) - n * 0.55); // a ball lens turns the picture upside down
    float F = 0.03 + 0.97 * pow(1 - saturate(dot(n, v)), 5.0);
    float3 c = mix(env.sample(envS, envUV(t), level(1)).rgb, env.sample(envS, envUV(r), level(1)).rgb, F) * f.misc.y;
    c += f.sunCol.rgb * f.misc.x * 1.6 * pow(saturate(dot(r, f.sunDir.xyz)), 60.0);
    if (splash) { // too small to show a picture of the garden: each gathers light from all around and glints in the sun
        c = mix(c, (f.sh[0].rgb * 0.2821 + shIrr(f.sh, float3(0, 1, 0))) * f.misc.y, 0.5);
        float glint = hash11(i.wp.x * 911 + i.wp.z * 577);
        c += f.sunCol.rgb * f.misc.x * 0.22 * glint * glint * smoothstep(0.6, 0.0, rr);
    }
    float blur = i.dim.x / i.dim.y;
    a *= mix(0.55, 1.0, blur) * i.thin;
    return float4(mix(dst.rgb, c, a), 1);
}

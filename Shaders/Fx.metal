// ---------------------------------------------------------------- small extras: probe copy, falling leaves, dust in the light
kernel void copyEnv(
    uint2 id [[thread_position_in_grid]], texture2d<float> a [[texture(0)]], texture2d<float, access::write> b [[texture(1)]]) {
    b.write(float4(a.read(id).rgb, 1), id);
}

static float3 qrot(float4 q, float3 v) { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
struct LeafV {
    float4 pos [[position]];
    float3 wp, n;
    float2 uv;
    float3 tint [[flat]];
    float kind [[flat]];
};
struct LeafG {
    float4 a, q, c;
};
vertex LeafV leafVS(
    uint vid [[vertex_id]], uint iid [[instance_id]], constant LeafG* L [[buffer(0)]], constant Frame& f [[buffer(3)]]) {
    const uint2 cr[6] = {{0, 0}, {1, 0}, {1, 1}, {0, 0}, {1, 1}, {0, 1}};
    uint cell = vid / 6;
    float2 uv = (float2(cell % 6, cell / 6) + float2(cr[vid % 6])) / 6 * 2 - 1;
    LeafG l = L[iid];
    LeafV o;
    float bend = l.c.w > 0.5 ? -0.75 : 0.35, r2 = dot(uv, uv);
    float3 p = float3(uv.x, -bend * r2 * 0.5, uv.y), n = normalize(float3(bend * uv.x, 1, bend * uv.y));
    o.wp = l.a.xyz + qrot(l.q, p) * l.a.w;
    o.n = qrot(l.q, n);
    o.uv = uv;
    o.tint = l.c.rgb;
    o.kind = l.c.w;
    o.pos = f.viewProj * float4(o.wp, 1);
    return o;
}
/// Palmate leaf: seven serrated lobes growing from the stalk.
static float mapleShape(float2 p, thread float& vein) {
    p.y += 0.38;
    float d = -1;
    vein = 1;
    const float ang[7] = {0, 0.62, -0.62, 1.22, -1.22, 1.95, -1.95}, len[7] = {1.32, 1.18, 1.18, 0.90, 0.90, 0.48, 0.48};
    for (int i = 0; i < 7; i++) {
        float c = cos(ang[i]), s = sin(ang[i]);
        float2 q = float2(p.x * c - p.y * s, p.x * s + p.y * c);
        float t = q.y / len[i];
        if (t < 0 || t > 1) continue;
        float w =
            len[i] * 0.215 * pow(t + 0.02, 0.62) * pow(1 - t, 0.85) * 1.9 * (1 + 0.16 * (fract(t * 11) - 0.5) * step(0.25, t));
        d = max(d, w - abs(q.x));
        vein = min(vein, smoothstep(0.0, 0.035, abs(q.x)));
    }
    return d;
}
/// Notched cherry petal, base at -y.
static float petalShape(float2 p) {
    float t = (p.y + 0.95) / 1.9;
    if (t < 0 || t > 1) return -1;
    float w = 0.74 * pow(sin(M_PI_F * min(0.05 + t * 0.82, 1.0)), 0.75), notch = 0.17 * saturate(1 - abs(p.x) * 5.5);
    return min(w - abs(p.x), 1 - notch - t);
}
fragment float4 leafFS(LeafV i [[stage_in]], constant Frame& f [[buffer(3)]], depth2d<float> sm [[texture(1)]],
    texture2d<float> gobo [[texture(2)]], texture2d<float> dep [[texture(4)]]) {
    float vein = 1;
    bool petal = i.kind > 0.5;
    if ((petal ? petalShape(i.uv) : mapleShape(i.uv * 1.02, vein)) < 0) discard_fragment();
    if (petal) vein = 0.6 + 0.4 * smoothstep(-1.0, 0.2, i.uv.y);
    if (plateVis(i.pos.xy, i.wp, f, dep) < 0.5) discard_fragment();
    float3 v = normalize(f.eye.xyz - i.wp), n = normalize(i.n), l = f.sunDir.xyz;
    if (dot(n, v) < 0) n = -n;
    float nl = dot(n, l), g = goboAt(i.wp, f, gobo) * f.misc.x;
    float3 alb = i.tint * mix(0.78, 1.0, vein);
    float3 c = alb * (f.sunCol.rgb * g * (saturate(nl) + saturate(-nl) * 0.75 * float3(1.0, 0.85, 0.6)) / M_PI_F +
                         shIrr(f.sh, n) * f.misc.y);
    float3 h = normalize(l + v);
    c += f.sunCol.rgb * g * 0.02 * pow(saturate(dot(n, h)), 30.0) * step(0.0, nl);
    float z = dot(i.wp - f.eye.xyz, f.fwd.xyz);
    c = mix(c, f.sh[0].rgb * 0.254, 1 - exp(-max(z - 1.0, 0.0) * f.focus.w));
    return float4(c, cocPx(z, f));
}

struct MoteV {
    float4 pos [[position]];
    float2 uv;
    float3 c [[flat]];
    float z [[flat]];
};
vertex MoteV moteVS(
    uint vid [[vertex_id]], uint iid [[instance_id]], constant Frame& f [[buffer(3)]], texture2d<float> gobo [[texture(2)]]) {
    const float2 cr[6] = {{-1, -1}, {1, -1}, {1, 1}, {-1, -1}, {1, 1}, {-1, 1}};
    float k = float(iid);
    float3 h = float3(hash11(k * 1.7 + 0.3), hash11(k * 2.3 + 5.1), hash11(k * 3.1 + 9.7));
    float t = f.eye.w, z = mix(0.55, 3.2, h.z * h.z);
    float2 n = fract(h.xy + float2(t * (0.004 + 0.006 * h.z), t * 0.0015 * (h.x - 0.3))) * 2.2 - 1.1;
    n += 0.03 * float2(sin(t * 0.31 + k), cos(t * 0.23 + k * 2));
    float3 p = f.eye.xyz + (f.fwd.xyz + f.right.xyz * n.x * f.right.w + f.up.xyz * n.y * f.up.w) * z;
    float g = goboAt(p, f, gobo) * f.misc.x, r = max(abs(cocPx(z, f)), f.view2.y * 0.00045),
          tw = 0.6 + 0.4 * sin(t * (0.7 + h.x) + k * 4);
    MoteV o;
    float4 q = f.viewProj * float4(p, 1);
    o.pos = float4(q.xy / q.w + cr[vid] * (r + 1) * 2 / f.view2.xy, 0.5, 1);
    if (q.w < 0.1) o.pos = float4(3, 3, 0, 1);
    o.uv = cr[vid] * (r + 1) / r;
    float px = f.view2.y / 1800;
    o.c = f.sunCol.rgb * g * tw * 0.020 * px * px / (r * r + 0.3 * px * px) * smoothstep(0.55, 0.8, z);
    o.z = z;
    return o;
}
fragment float4 moteFS(MoteV i [[stage_in]], constant Frame& f [[buffer(3)]], texture2d<float> dep [[texture(4)]]) {
    float r = length(i.uv);
    float a = smoothstep(1.02, 0.86, r);
    float2 puv = plateUV(i.pos.xy / f.view2.xy, f);
    float z = f.sh[0].w / max(dep.sample(plateS, puv).r, 1e-4);
    return float4(i.c * a * smoothstep(-0.05, 0.05, z - i.z), 1);
}

// ---------------------------------------------------------------- plumage pattern
/// Colours of one variety, linear albedo; `dark` is the cap, chin and collar.
struct Pal {
    float3 back, breast, belly, rump, dark, white, coverts, secondaries, primaries, tail;
    float2 line; // height at which the breast turns into the belly
};
constant Pal pals[3] = {
    {
        // silver
        float3(0.2706, 0.2815, 0.3156),
        float3(0.3086, 0.3179, 0.3494),
        float3(0.5547, 0.5125, 0.5004),
        float3(0.1769, 0.1829, 0.2054),
        float3(0.0932, 0.0962, 0.1102),
        float3(0.8830, 0.8727, 0.8524),
        float3(0.2663, 0.2771, 0.3097),
        float3(0.1944, 0.2026, 0.2293),
        float3(0.1260, 0.1317, 0.1530),
        float3(0.0771, 0.0799, 0.0926),
        float2(5.75, 3.85),
    },
    {
        // sakura
        float3(0.1522, 0.1726, 0.2176),
        float3(0.1899, 0.2101, 0.2578),
        float3(0.5547, 0.3942, 0.3746),
        float3(0.0154, 0.0159, 0.0198),
        float3(0.0070, 0.0070, 0.0091),
        float3(0.8933, 0.8830, 0.8626),
        float3(0.1483, 0.1684, 0.2129),
        float3(0.0962, 0.1069, 0.1332),
        float3(0.0495, 0.0534, 0.0682),
        float3(0.0056, 0.0056, 0.0073),
        float2(5.5, 4.55),
    },
    {
        // cream
        float3(0.7643, 0.6779, 0.5789),
        float3(0.8166, 0.7398, 0.6497),
        float3(0.7931, 0.5871, 0.4420),
        float3(0.6725, 0.5080, 0.3682),
        float3(0.6994, 0.4780, 0.3074),
        float3(0.9141, 0.8933, 0.8524),
        float3(0.7643, 0.6779, 0.5789),
        float3(0.6994, 0.5789, 0.4563),
        float3(0.6121, 0.4635, 0.3310),
        float3(0.5547, 0.3746, 0.2423),
        float2(5.6, 4.4),
    },
};
/// Varieties: 0 white, 1 silver, 2 sakura, 3 cream.
static bool isSakura(float morph) { return morph > 1.5 && morph < 2.5; }
static bool isCream(float morph) { return morph > 2.5; }

/// Rest-space plumage colour (cm). Linear albedo.
static float3 plumage(float3 p, float morph, float seed) {
    float az = abs(p.z);
    if (morph < 0.5) { // white
        float3 c = float3(0.830, 0.822, 0.802);
        c = mix(c, float3(0.80, 0.775, 0.735), 0.35 * smoothstep(4.6, 2.6, p.y)); // slightly warm underside
        return c * (0.985 + 0.03 * seed);
    }
    constant Pal& C = pals[clamp(int(morph + 0.5) - 1, 0, 2)];
    float3 c = mix(C.breast, C.back, smoothstep(-0.2, 1.2, dot(p - float3(0.6, 6.2, 0), float3(-0.55, 0.83, 0))));
    float bl = smoothstep(C.line.x, C.line.y, p.y + 0.12 * p.x + 0.35 * (seed - 0.5)) * smoothstep(-4.2, -2.2, p.x);
    c = mix(c, C.belly, bl * 0.92);
    float under = smoothstep(0.35, -0.35, dot(p - float3(-3.4, 2.95, 0), float3(-0.48, 0.88, 0))); // below the tail axis
    c = mix(c, C.white, smoothstep(-2.0, -3.1, p.x) * under);
    c = mix(c, C.rump, smoothstep(-2.7, -4.6, p.x + 0.3 * (seed - 0.5)) * (1 - under));
    // head markings
    float2 q = p.xy - float2(2.02, 8.02);
    q = float2(q.x * 0.995 + q.y * 0.10, -q.x * 0.10 + q.y * 0.995);
    float e = length(q / float2(1.30, 0.585));
    float side = smoothstep(0.30, 0.55, az);
    float cap = smoothstep(7.55, 8.15, p.y + 0.36 * (p.x - 1.0) + 0.10 * (seed - 0.5)) *
                smoothstep(-0.25, 0.75, p.x + 0.55 * (p.y - 8.2));
    float chin = smoothstep(7.25, 7.55, p.y + 0.30 * (p.x - 2.6)) * smoothstep(1.7, 2.2, p.x);
    c = mix(c, C.dark, max(cap, chin));
    float collar = smoothstep(1.34, 1.14, e) * smoothstep(6.9, 7.3, p.y);
    c = mix(c, C.dark * 1.06, collar * side * 0.9);
    c = mix(c, C.white, smoothstep(1.06, 0.95, e + 0.07 * (seed - 0.5) + 0.13 * (vnoise3(p * 6.5) - 0.5)) * side);
    if (isSakura(morph)) { // white feathers scattered like cherry petals: over the breast and a few on the forehead
        float r = fract(seed * 91.7);
        float chest = smoothstep(1.05, 0.40, length((p - float3(2.35, 5.75, 0)) / float3(1.7, 1.45, 2.1)));
        float petals = smoothstep(0.60, 0.67, vnoise3(p * 2.4 + 40) + 0.20 * (r - 0.5)) * chest;
        float salt = step(1 - 0.075 * smoothstep(1.3, 0.2, length(p - float3(3.1, 9.45, 0))) - 0.005 * cap, r) * 0.9;
        c = mix(c, C.white, max(petals, salt));
    }
    return c * (0.95 + 0.10 * seed);
}

// ---------------------------------------------------------------- skinning
struct SkinM {
    float3x3 r;
    float3 t;
};
static SkinM blend(const device Bone* b, uint ids, uint ws) {
    float4 r0 = 0, r1 = 0, r2 = 0;
    for (uint k = 0; k < 4; k++) {
        float w = float((ws >> (8 * k)) & 255) / 255.0;
        if (w <= 0) continue;
        const device Bone& B = b[(ids >> (8 * k)) & 255];
        r0 += B.r0 * w;
        r1 += B.r1 * w;
        r2 += B.r2 * w;
    }
    SkinM m;
    m.r = float3x3(float3(r0.x, r1.x, r2.x), float3(r0.y, r1.y, r2.y), float3(r0.z, r1.z, r2.z));
    m.t = float3(r0.w, r1.w, r2.w);
    return m;
}
/// Matrix at position `t` along the neck, 0 at the shoulders and 1 at the head.
static SkinM neckSkin(const device Bone* b, float t) {
    float s = t * 6, k = min(floor(s), 5.0), f = s - k;
    const device Bone& A = b[int(k)];
    const device Bone& C = b[int(k) + 1];
    float4 r0 = mix(A.r0, C.r0, f), r1 = mix(A.r1, C.r1, f), r2 = mix(A.r2, C.r2, f);
    SkinM m;
    m.r = float3x3(float3(r0.x, r1.x, r2.x), float3(r0.y, r1.y, r2.y), float3(r0.z, r1.z, r2.z));
    m.t = float3(r0.w, r1.w, r2.w);
    return m;
}
constant float3 neckAxis = float3(1.25, 1.75, 0) / 4.625, neckRoot = float3(0.90, 6.75, 0); // same as BirdShape.neckT
static bool onNeck(uint ids, uint ws) {
    for (uint i = 0; i < 4; i++)
        if (((ws >> (8 * i)) & 255) > 0 && ((ids >> (8 * i)) & 255) > 6) return false;
    return true;
}
/// How far bending the neck pulls the skin apart along `tg`, in centimetres per neck joint; negative where it is squeezed. Stretched skin lays its feathers flat.
static float neckStretch(const device Bone* b, uint ids, uint ws, float3 p, float3 tg) {
    float k = 0;
    for (uint i = 0; i < 4; i++) {
        uint id = (ids >> (8 * i)) & 255;
        float w = float((ws >> (8 * i)) & 255) / 255.0;
        if (w > 0 && id > 6) return 0;
        k += w * float(id);
    }
    if (k < 0.03) return 0;
    int i = clamp(int(k), 0, 5);
    const device Bone& A = b[i];
    const device Bone& C = b[i + 1];
    float4 q = float4(p, 1);
    float3 d = float3(dot(A.r0 - C.r0, q), dot(A.r1 - C.r1, q), dot(A.r2 - C.r2, q)),
           a = float3(dot(A.r0.xyz, tg), dot(A.r1.xyz, tg), dot(A.r2.xyz, tg));
    return dot(d, a) / dot(a, a) * smoothstep(0.0, 0.5, k);
}

// ---------------------------------------------------------------- lighting shared by all bird parts
constexpr sampler shadowS(coord::normalized, address::clamp_to_edge, filter::linear, compare_func::less_equal);
constexpr sampler linClamp(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler envS(coord::normalized, s_address::repeat, t_address::clamp_to_edge, filter::linear, mip_filter::linear);

/// Fraction of canopy light reaching a world position. Four leaf layers drift independently.
static float goboAt(float3 p, constant Frame& f, texture2d<float> gobo) {
    if (f.misc.w < 0.5) return 1;
    float3 s = f.sunDir.xyz, X = normalize(cross(float3(0, 1, 0), s)), Y = cross(s, X);
    float2 uv = float2(dot(p, X), dot(p, Y)) * f.goboA.z + f.goboA.xy;
    float t = f.eye.w, g = f.wind.z;
    float4 v;
    v.x = gobo.sample(linClamp, uv + g * 0.010 * float2(sin(t * 0.61), cos(t * 0.47))).x;
    v.y = gobo.sample(linClamp, uv + g * 0.013 * float2(sin(t * 0.83 + 1.3), cos(t * 0.71 + 0.4))).y;
    v.z = gobo.sample(linClamp, uv + g * 0.008 * float2(sin(t * 1.13 + 2.9), cos(t * 0.93 + 1.9))).z;
    v.w = gobo.sample(linClamp, uv + g * 0.015 * float2(sin(t * 0.52 + 4.1), cos(t * 0.66 + 3.3))).w;
    return v.x * v.y * v.z * v.w;
}
/// Soft sun visibility. `soft` is the penumbra radius in metres, `trans` the light diffusion depth into plumage in metres.
static float sunShadow(float3 p, float3 n, constant Frame& f, depth2d<float> sm, float2 px, float bias, float soft) {
    float4 c = f.shadowVP * float4(p + n * bias, 1);
    float3 q = c.xyz;
    float2 uv = float2(q.x * 0.5 + 0.5, 0.5 - q.y * 0.5);
    if (any(uv < 0.002) || any(uv > 0.998)) return 1;
    float a = ign(px) * 6.2831853, ca = cos(a), sa = sin(a), r = max(soft / (f.sunDir.w * f.sunCol.w), 1.2 / f.sunCol.w), s = 0;
    for (int i = 0; i < 12; i++) {
        float k = sqrt((float(i) + 0.5) / 12.0), th = float(i) * 2.3999632;
        float2 o = float2(cos(th), sin(th)) * k * r;
        o = float2(o.x * ca - o.y * sa, o.x * sa + o.y * ca);
        s += sm.sample_compare(shadowS, uv + o, q.z - 0.0004);
    }
    return s / 12;
}

static float3 envL(texture2d<float> env, float3 r, float lod) {
    float2 u = float2(atan2(r.x, -r.z) / 6.2831853 + 0.5, acos(clamp(r.y, -1.0, 1.0)) / M_PI_F);
    return env.sample(envS, u, level(lod)).rgb;
}
static float ggx(float nh, float a) {
    float a2 = a * a, d = nh * nh * (a2 - 1) + 1;
    return a2 / (M_PI_F * d * d);
}

/// Water between the barbs lets less light out again, so wet feathers are darker, dark ones more so than pale ones.
static float3 soaked(float3 alb, float wet) { return alb * mix(float3(1), 0.32 + 0.36 * alb, wet); }
/// The film of water on wet feathers: the sun and the surroundings mirrored in small, uneven patches.
static float3 wetShine(float3 wp, float3 n, float3 v, float wet, float sun, float occ, constant Frame& f, texture2d<float> env) {
    float3 l = f.sunDir.xyz, h = normalize(l + v);
    float F = 0.02 + 0.98 * pow(1 - saturate(dot(n, v)), 5.0);
    float3 c = f.sunCol.rgb * f.misc.x * sun * saturate(dot(n, l)) * ggx(saturate(dot(n, h)), 0.10) * 0.015;
    c += envL(env, reflect(-v, n), 2.5) * f.misc.y * F * occ;
    return c * wet;
}

struct BirdFrag {
    float4 c [[color(0)]];
    float2 d [[color(1)]];
};
/// 1 where the bird is in front of the baked garden, fading over about a millimetre.
static float plateVis(float2 px, float3 wp, constant Frame& f, texture2d<float> dep) {
    if (f.sh[2].w < 0.5) return 1;
    float2 u = px / f.view2.xy, n = (float2(u.x * 2 - 1, 1 - u.y * 2) - f.plate.zw) / f.plate.xy;
    float z = f.sh[0].w / max(dep.sample(linClamp, float2(n.x * 0.5 + 0.5, 0.5 - n.y * 0.5)).r, 1e-4);
    return smoothstep(-0.0016, 0.0008, z - dot(wp - f.eye.xyz, f.fwd.xyz));
}
static BirdFrag emit(float3 c, float a, float3 wp, constant Frame& f) {
    BirdFrag o;
    o.c = float4(min(c, 60.0), a);
    o.d = float2(dot(wp - f.eye.xyz, f.fwd.xyz), 1);
    return o;
}

// ---------------------------------------------------------------- contour feathers
struct ContourG {
    packed_float3 p;
    float len;
    packed_float3 n;
    float wid;
    packed_float3 t;
    float curv;
    uint bones, weights;
    float seed, lift;
    float ao, under, region, soft;
};
struct FeatherOut {
    float4 pos [[position]];
    float3 wp;
    float3 n;
    float3 ns;
    float3 tan;
    float3 rest;
    float2 uv;
    float3 col;
    float ao;
    float lay [[flat]];
    float seed [[flat]];
    float kind [[flat]];
    float wet [[flat]];
    float sun, occ;
};
constant int CROWS = 6;

static void contourPoint(ContourG f, constant Bird& B, const device Bone* bones, float s, float x, float t, float pull, bool neck,
    float wet, thread float3& wp, thread float3& wn, thread float3& ns, thread float3& wt, thread float3& rest) {
    float3 n = f.n, tg = f.t, b = cross(n, tg);
    float L = f.len * (1 - 0.45 * smoothstep(0.04, 0.28, -pull)), flat = smoothstep(0.02, 0.22, abs(pull));
    float folded = 1 - smoothstep(0.02, 0.4, f.p.z > 0 ? B.wingR[0].w : B.wingL[0].w), un = max(f.under, 0.0) * folded,
          ov = max(-f.under, 0.0) * folded;
    float fl = mix(B.params.x, B.tailP.w, smoothstep(0.35, 0.85, f.region));
    fl *= mix(1.0, 0.45, f.region) * (1 - 0.62 * flat);
    float lift = f.lift * mix(1.0, 0.55, f.region) * (1 - 0.6 * flat) + fl * (0.24 + 0.20 * f.soft);
    lift = mix(lift, 0.03, un);
    lift += B.params.z * 0.18 * sin(t * 88 + f.seed * 6.28 + f.p.x * 1.5);
    float th = lift - (f.curv * L + 0.10 + 0.16 * fl) * s * 0.5;
    float ct = cos(th), st = sin(th);
    float puff = fl * (0.26 + 0.12 * f.soft) * (1 - 0.6 * f.region) - un * 0.24 + ov * (0.27 + 0.08 * f.soft);
    float3 p = float3(f.p) + n * puff + tg * (L * s * ct) + n * (L * s * st);
    float w = f.wid * (0.5 + 0.10 * flat) * mix(0.55, 1.0, smoothstep(0.0, 0.5, s));
    if (wet > 0) { // water draws the tips of neighbouring feathers together into strands
        float cell = mix(0.62, 0.34, f.region);
        float3 c = (floor(float3(f.p) / cell + 0.5 * f.p.y) + 0.5 - 0.5 * f.p.y) * cell - float3(f.p);
        p += (b * dot(c, b) * 0.95 + n * (0.10 * hash31(floor(float3(f.p) / cell)) - 0.04) * f.len) * (wet * s * s);
        w *= 1 - 0.55 * wet * s;
    }
    p += b * x * w - n * x * x * w * 0.22;
    float3 nn = normalize(n * cos(th - 0.10 * s) - tg * sin(th - 0.10 * s) * 1.1 + b * x * 0.42);
    // on the stretched side of a bend every point follows the skin below it, so feathers wrap around it instead of standing off
    SkinM m;
    if (neck)
        m = neckSkin(
            bones, saturate(dot(float3(f.p) + tg * (L * s * mix(0.7, 1.0, smoothstep(-0.02, 0.08, pull))) - neckRoot, neckAxis)));
    else
        m = blend(bones, f.bones, f.weights);
    wp = m.r * p + m.t;
    wn = normalize(m.r * nn);
    ns = normalize(m.r * n);
    wt = normalize(m.r * (tg * ct + n * st));
    rest = float3(f.p) + tg * L * (0.15 + 0.75 * s) + b * x * w * 0.8;
}
/// Plumage shading: diffusion between barbs, soft terminator, rim glow and a faint silky sheen.
/// `sun` is canopy light times bird shadow, `occ` the ambient occlusion by body parts; both are evaluated per feather or per vertex.
static float3 shadePlume(float3 wp, float3 n, float3 ns, float3 tg, float3 v, float3 alb, float ao, float thin, float sun,
    float occ, constant Frame& f, constant Bird& B) {
    float3 l = f.sunDir.xyz, E = f.sunCol.rgb * f.misc.x;
    float w = 0.28, d = saturate((dot(n, l) + w) / (1 + w));
    d = d * d * 0.35 + d * 0.65;
    d /= (1 + w * 0.6);
    float3 mult = mix(alb, sqrt(alb), 0.18); // light scattered several times picks up less colour
    float3 col = mult * E * sun * d / M_PI_F;
    // light coming through the loose feather edges towards the viewer
    float b = saturate(dot(-v, l) * 0.5 + 0.5);
    b *= b;
    col += alb * E * mix(sun, 1.0, 0.2) * step(0.02, sun) * b * b * thin * 0.20;
    // silky anisotropic sheen along the barbs
    float3 h = normalize(l + v);
    float th = dot(tg, h), sp = pow(saturate(1 - th * th), 13.0) * saturate(dot(ns, l));
    col += E * sun * sp * 0.012;
    // ambient, occluded by neighbouring body parts and the ground
    float gnd = saturate((wp.y - B.lids.w) / 0.055);
    float3 amb = shIrr(f.sh, normalize(mix(n, ns, 0.35))) * f.misc.y * mix(0.55, 1.0, saturate(gnd + 0.55 * saturate(ns.y)));
    occ = max(occ, 0.30 + 0.30 * alb.g);
    col += mult * (0.35 + 0.65 * ao) * amb * mix(occ, 1.0, 0.25 * alb);
    float fz = 1 - saturate(dot(n, v));
    fz *= fz;
    col += shIrr(f.sh, reflect(-v, ns)) * f.misc.y * fz * fz * 0.05 * ao * occ;
    return col;
}
/// Noise-free sun visibility for per-vertex and per-feather evaluation.
static float sunShadowV(float3 p, float3 n, constant Frame& f, depth2d<float> sm, float bias, float soft) {
    float3 q = (f.shadowVP * float4(p + n * bias, 1)).xyz;
    float2 uv = float2(q.x * 0.5 + 0.5, 0.5 - q.y * 0.5);
    if (any(uv < 0.002) || any(uv > 0.998)) return 1;
    float r = max(soft / (f.sunDir.w * f.sunCol.w), 1.2 / f.sunCol.w), s = 0;
    const float2 o[8] = {
        {-0.33, -0.94}, {0.44, -0.55}, {-0.72, -0.23}, {0.94, 0.06}, {0.09, 0.12}, {-0.45, 0.50}, {0.52, 0.70}, {-0.08, 0.96}};
    for (int i = 0; i < 8; i++) s += sm.sample_compare(shadowS, uv + o[i] * r, q.z - 0.0004, level(0));
    return s / 8;
}

// ---------------------------------------------------------------- culling and per-feather light
struct FVis {
    uint idx;
    float sunA, sunB;
    half occ, wet;
    half4 colA, colB;
};
struct DrawArgs {
    uint indexCount;
    atomic_uint instances;
    uint indexStart;
    int baseVertex;
    uint baseInstance;
};
kernel void cullFeathers(uint id [[thread_position_in_grid]], const device ContourG* F [[buffer(0)]],
    constant Bird& B [[buffer(1)]], const device Bone* bones [[buffer(2)]], constant Frame& f [[buffer(3)]],
    device FVis* out [[buffer(4)]], device DrawArgs& args [[buffer(5)]], depth2d<float> sm [[texture(1)]],
    texture2d<float> gobo [[texture(2)]]) {
    ContourG g = F[id];
    bool right = g.p.z > 0;
    if (g.under > 0.93 && (right ? B.wingR[0].w : B.wingL[0].w) < 0.02) return; // completely covered by the folded wing
    SkinM m = blend(bones, g.bones, g.weights);
    float3 t = float3(g.t), n0 = float3(g.n), r0 = float3(g.p);
    {
        float fd = 1 - smoothstep(0.02, 0.4, right ? B.wingR[0].w : B.wingL[0].w),
              fl = mix(B.params.x, B.tailP.w, smoothstep(0.35, 0.85, g.region)) * mix(1.0, 0.45, g.region);
        r0 += n0 * (fl * (0.32 + 0.12 * g.soft) * (1 - 0.6 * g.region) + max(-g.under, 0.0) * fd * (0.27 + 0.08 * g.soft));
    }
    float3 wp = m.r * (r0 + t * g.len * 0.55) + m.t, n = normalize(m.r * n0);
    float3 v = normalize(f.eye.xyz - wp);
    float fl = max(B.params.x, B.tailP.w);
    if (dot(n, v) < -0.30 - 0.25 * fl) return;
    float4 c = f.viewProj * float4(wp, 1);
    if (any(abs(c.xy) > c.w * 1.0 + 0.02)) return;
    FVis o;
    o.idx = id;
    float3 pa = m.r * (r0 + t * g.len * 0.35) + m.t, pb = m.r * (r0 + t * g.len * 0.92) + m.t;
    float go = goboAt(wp, f, gobo);
    o.sunA = go * sunShadowV(pa, n, f, sm, 0.0018, 0.0024);
    o.sunB = go * sunShadowV(pb, n, f, sm, 0.0018, 0.0024);
    o.occ = half(sphereOcc(B.occ, 8, wp + n * 0.004, n));
    // wet through below, in patches while it dries
    float wb = B.params.y;
    o.wet = wb > 0 ? half(saturate(wb * 1.7 - 0.7 * vnoise3(r0 * 1.1) - 0.25 * smoothstep(3.5, 7.5, r0.y) * (1 - wb))) : 0.0h;
    float3 mid = plumage(r0 + t * g.len * 0.6, B.params.w, g.seed);
    o.colA = half4(half3(mix(mid, plumage(r0 + t * g.len * 0.35, B.params.w, g.seed), 0.65)),
        half(neckStretch(bones, g.bones, g.weights, g.p, t)));
    o.colB = half4(half3(mix(mid, plumage(r0 + t * g.len * 0.88, B.params.w, g.seed), 0.65)), onNeck(g.bones, g.weights) ? 1 : 0);
    out[atomic_fetch_add_explicit(&args.instances, 1, memory_order_relaxed)] = o;
}

// Feathers have a second set of shaders for wet birds, so that the dry ones cost nothing extra.
static FeatherOut contourVertex(bool wetBird, uint vid, uint iid, const device ContourG* F, constant Bird& B,
    const device Bone* bones, constant Frame& fr, const device FVis* vis) {
    FVis k = vis[iid];
    ContourG f = F[k.idx];
    float s = float(vid / 3) / float(CROWS - 1), x = float(vid % 3) - 1;
    FeatherOut o;
    o.wet = wetBird ? float(k.wet) : 0;
    contourPoint(f, B, bones, s, x, fr.eye.w, k.colA.w, k.colB.w > 0.5, o.wet, o.wp, o.n, o.ns, o.tan, o.rest);
    float u = saturate((s - 0.35) / 0.57);
    o.pos = fr.viewProj * float4(o.wp, 1);
    o.uv = float2(x, s);
    o.col = mix(float3(k.colA.rgb), float3(k.colB.rgb), u);
    o.sun = mix(k.sunA, k.sunB, u);
    o.occ = k.occ;
    o.ao = f.ao;
    o.lay = floor(f.seed * 7.99);
    o.seed = f.seed;
    o.kind = f.region;
    return o;
}
vertex FeatherOut contourVS(uint vid [[vertex_id]], uint iid [[instance_id]], const device ContourG* F [[buffer(0)]],
    constant Bird& B [[buffer(1)]], const device Bone* bones [[buffer(2)]], constant Frame& fr [[buffer(3)]],
    const device FVis* vis [[buffer(4)]]) {
    return contourVertex(false, vid, iid, F, B, bones, fr, vis);
}
vertex FeatherOut contourWetVS(uint vid [[vertex_id]], uint iid [[instance_id]], const device ContourG* F [[buffer(0)]],
    constant Bird& B [[buffer(1)]], const device Bone* bones [[buffer(2)]], constant Frame& fr [[buffer(3)]],
    const device FVis* vis [[buffer(4)]]) {
    return contourVertex(true, vid, iid, F, B, bones, fr, vis);
}
static BirdFrag contourFragment(bool wetBird, FeatherOut i, constant Bird& B, constant Frame& f, texture2d_array<float> tex,
    texture2d<float> env, texture2d<float> dep) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear, max_anisotropy(2));
    float2 uv = float2(i.uv.x * 0.5 + 0.5, i.uv.y);
    float4 t = tex.sample(s, uv, uint(i.lay));
    float lod = tex.calculate_clamped_lod(s, uv);
    float a = saturate(t.a * (1 + 0.18 * lod));
    a *= mix(1.0, smoothstep(1.02, 0.50, i.uv.y), 0.75 * max(B.params.x, B.tailP.w));
    a = saturate(a + (ign(i.pos.xy + i.seed * 71) - 0.5) * 0.24 * step(0.02, a) * step(a, 0.98));
    a *= plateVis(i.pos.xy, i.wp, f, dep);
    if (a < 0.10) discard_fragment();
    float3 v = normalize(f.eye.xyz - i.wp);
    float3 n = normalize(i.n);
    {
        float k = dot(n, v);
        if (k < 0.02) n = normalize(n + v * (0.02 - k));
    }
    float3 ns = normalize(i.ns), tg = normalize(i.tan);
    {
        float k = dot(ns, v);
        if (k < 0.0) ns = normalize(ns - v * k * 1.4);
    }
    float3 bt = normalize(cross(ns, tg));
    n = normalize(n + bt * (t.g - 0.5) * 0.55 + tg * (t.b - 0.5) * 0.30);
    n = normalize(mix(ns, n, mix(0.42, 0.22, i.kind)));
    float contact = mix(smoothstep(0.50, 0.86, i.uv.y), 1.0, i.kind); // soft shadow of the feather lying on top
    float ao = i.ao * mix(mix(0.80, 0.93, i.kind), 1.0, smoothstep(0.10, 0.70, i.uv.y));
    ao *= mix(0.84, 1.0, contact);
    float tone = mix(0.95 + 0.10 * t.r, 1.0, 0.4 * i.kind);
    float3 alb = i.col * tone * mix(0.97, 1.0, contact);
    float edge = smoothstep(0.75, 1.0, i.uv.y);
    if (B.params.w > 0.5) alb *= mix(1.03, 0.93, edge * (1 - i.kind));
    if (wetBird) alb = soaked(alb, i.wet);
    float thin = mix(0.35, 1.0, 1 - t.a);
    float3 c = shadePlume(i.wp, n, ns, tg, v, alb, ao, thin, i.sun, i.occ, f, B);
    if (wetBird) c += wetShine(i.wp, normalize(n + 0.5 * (n - ns)), v, i.wet, i.sun, i.occ * ao, f, env);
    return emit(c, a, i.wp, f);
}
fragment BirdFrag contourFS(FeatherOut i [[stage_in]], constant Bird& B [[buffer(1)]], constant Frame& f [[buffer(3)]],
    texture2d_array<float> tex [[texture(0)]], texture2d<float> env [[texture(3)]], texture2d<float> dep [[texture(4)]]) {
    return contourFragment(false, i, B, f, tex, env, dep);
}
fragment BirdFrag contourWetFS(FeatherOut i [[stage_in]], constant Bird& B [[buffer(1)]], constant Frame& f [[buffer(3)]],
    texture2d_array<float> tex [[texture(0)]], texture2d<float> env [[texture(3)]], texture2d<float> dep [[texture(4)]]) {
    return contourFragment(true, i, B, f, tex, env, dep);
}

// ---------------------------------------------------------------- flight feathers
struct QuillG {
    float4 a, b, c, d;
}; // a: len wid height asym | b: foldRoot foldAng kind | c: openRoot openAng order | d: seed side curve isTail
constant float BX0 = -8.4, BX1 = 2.4, BB0 = -0.6, BB1 = 5.4;

/// The front of the folded wing follows the neck exactly like the feathers around it. `t` is the position along the neck.
/// `plane` returns the position in the wing plane and, in z, the position along the neck.
static float3 quillPos(
    QuillG q, constant Bird& B, texture2d<float> bedP, texture2d<float> bedN, float s, float x, thread float3& plane) {
    constexpr sampler ls(coord::normalized, address::clamp_to_edge, filter::linear);
    float side = q.d.y;
    constant float4* W = side > 0 ? B.wingR : B.wingL;
    float L = q.a.x, kind = q.b.w;
    float wL = q.a.y * q.a.w, wT = q.a.y * (1 - q.a.w), wx = x > 0 ? x * wL : x * wT;
    if (q.d.w > 0.5) { // tail feather in the tail frame (x back, z lateral)
        float sp = B.tailP.x, ang = mix(q.b.z, q.c.z, sp), z0 = mix(q.b.y, q.c.y, sp);
        float3 r = float3(-3.30, 3.30, 0);
        float ta = 0.415;
        float3 ax = float3(-cos(ta), -sin(ta), 0), up = float3(-sin(ta), cos(ta), 0);
        float2 d = float2(cos(ang), sin(ang)), n2 = float2(-sin(ang), cos(ang));
        float2 pl = float2(0, z0) + d * L * s + n2 * wx * (side > 0 ? 1.0 : -1.0);
        plane = float3(pl, 0);
        float h = q.a.z - 0.035 * abs(x) * abs(x) - 0.020 * pl.x * pl.x * 0.35 - abs(pl.y) * abs(pl.y) * 0.06 * (1 - sp);
        return r + ax * pl.x + up * h + float3(0, 0, 1) * pl.y;
    }
    float open = W[0].w, e = smoothstep(0.0, 1.0, open);
    float2 root = mix(q.b.xy, q.c.xy, e);
    float bend = q.d.z * mix(0.6, 1.0, e), ang = mix(q.b.z, q.c.z, e) - bend * s * 0.5;
    float2 d = float2(-cos(ang), sin(ang)), n2 = float2(sin(ang), cos(ang));
    float2 pl = root + d * L * s + n2 * wx;
    plane = float3(pl, 0);
    float cam = -0.10 * x * x * q.a.y, h = q.a.z + cam * 0.5;
    float wf = 1 - smoothstep(0.02, 0.42, open);
    float3 pf = 0, po = 0;
    if (wf > 0) {
        float2 uv = float2((pl.x - BX0) / (BX1 - BX0), (pl.y - BB0) / (BB1 - BB0));
        uv = (uv * float2(71, 39) + 0.5) / float2(72, 40);
        float4 P4 = bedP.sample(ls, uv, level(0));
        float3 P = P4.xyz, N = bedN.sample(ls, uv, level(0)).xyz;
        plane.z = P4.w * wf;
        // tuck the leading edge under the breast feathers, let the tips rest on the rump
        float jit = (q.d.x - 0.5) * smoothstep(0.2, 1.2, pl.x);
        float tuck = 0.30 * jit + 0.42 * smoothstep(-1.1, 0.7, pl.x) * smoothstep(1.7, 3.3, pl.y) +
                     0.60 * smoothstep(-0.12, 0.75, pl.x) + 0.14 * smoothstep(2.9, 3.7, pl.y) +
                     0.34 * smoothstep(1.35, 0.30, pl.y) * smoothstep(-5.6, -3.9, pl.x);
        float puff = B.params.x * 0.20;
        pf = P + N * (h + 0.03 + puff - tuck);
        pf.z *= side;
    }
    if (wf < 1) {
        float2 r2 = pl - float2(0, 0.9);
        float camb = W[2].w;
        float hh = h * 0.8 - 0.050 * camb * (r2.x + 1.2) * (r2.x + 1.2) - 0.012 * r2.y * r2.y +
                   W[1].w * max(r2.y, 0.0) * max(r2.y, 0.0) * 0.022;
        po = W[0].xyz + W[1].xyz * r2.x + W[2].xyz * r2.y + W[3].xyz * hh;
    }
    return mix(po, pf, wf);
}
constant int QROWS = 8;
constant int QCOLS = 5;
vertex FeatherOut quillVS(uint vid [[vertex_id]], uint iid [[instance_id]], const device QuillG* Q [[buffer(0)]],
    constant Bird& B [[buffer(1)]], const device Bone* bones [[buffer(2)]], constant Frame& fr [[buffer(3)]],
    texture2d<float> bedP [[texture(0)]], texture2d<float> bedN [[texture(1)]], depth2d<float> sm [[texture(2)]],
    texture2d<float> gobo [[texture(3)]]) { // the same for wet birds
    QuillG q = Q[iid];
    int r = int(vid) / QCOLS, c = int(vid) % QCOLS;
    float s = float(r) / float(QROWS - 1), x = float(c) / float(QCOLS - 1) * 2 - 1;
    FeatherOut o;
    float3 pl, tmp;
    float ds = r == QROWS - 1 ? -0.02 : 0.02, dx = c == QCOLS - 1 ? -0.1 : 0.1;
    float3 p = quillPos(q, B, bedP, bedN, s, x, pl), ps = quillPos(q, B, bedP, bedN, s + ds, x, tmp),
           px = quillPos(q, B, bedP, bedN, s, x + dx, tmp);
    float3 ts = (ps - p) * sign(ds), tx = (px - p) * sign(dx), n = normalize(cross(ts, tx));
    if (q.d.w > 0.5 ? n.y < 0 : dot(n, float3(0, 0.35, q.d.y)) < 0) n = -n;
    SkinM M;
    if (q.d.w > 0.5)
        M = blend(bones, 8, 255);
    else
        M = neckSkin(bones, pl.z);
    float3x3 R = M.r;
    o.wp = R * p + M.t;
    o.n = normalize(R * n);
    o.ns = o.n;
    o.tan = normalize(R * ts);
    o.rest = float3(pl.xy, q.a.y);
    o.pos = fr.viewProj * float4(o.wp, 1);
    o.uv = float2(x, s);
    float kind = q.b.w, m = B.params.w;
    float3 col;
    if (m < 0.5)
        col = float3(0.835, 0.826, 0.806);
    else {
        constant Pal& C = pals[clamp(int(m + 0.5) - 1, 0, 2)];
        float3 cov = C.coverts, sec = C.secondaries, pri = C.primaries, tl = C.tail;
        col = kind < 0.5   ? pri
              : kind < 1.5 ? sec
              : kind < 2.5 ? mix(sec, cov, 0.45)
              : kind < 3.5 ? mix(pri, cov, 0.45)
              : kind > 8.5 ? tl
              : kind > 7.5 ? cov * 1.15
              : kind > 6.5 ? pri
                           : cov;
    }
    o.col = col * (0.965 + 0.07 * q.d.x);
    o.ao = 1;
    o.lay = q.a.x;
    o.seed = q.d.x;
    o.kind = kind;
    o.wet = saturate(B.params.y * 1.3 - 0.3 * q.d.x);
    float3 v = normalize(fr.eye.xyz - o.wp), nf = o.n;
    bool lit = dot(nf, fr.sunDir.xyz) > 0;
    o.sun = goboAt(o.wp, fr, gobo) * sunShadowV(o.wp, lit ? nf : fr.sunDir.xyz, fr, sm, lit ? 0.0016 : 0.004, 0.0013);
    o.occ = sphereOcc(B.occ, 8, o.wp + nf * 0.004, nf);
    (void)v;
    return o;
}
static BirdFrag quillFragment(bool wetBird, FeatherOut i, constant Bird& B, constant Frame& f, texture2d_array<float> tex,
    texture2d<float> env, texture2d<float> dep) {
    float x = i.uv.x, s = i.uv.y, L = i.lay, W = i.rest.z, k = i.kind;
    bool flight = k < 2.5 || k > 8.5, small = k > 3.5 && k < 8.5;
    // outline: tapered base, rounded tip (blunter for tertials, coverts and tail)
    float tipLen = k < 0.5 ? 0.24 : (k > 8.5 ? 0.13 : (flight ? 0.17 : 0.42));
    float ts = saturate((s - (1 - tipLen)) / tipLen), wTip = sqrt(max(0.0, 1 - ts * ts));
    if (k < 0.5) wTip = pow(max(0.0, 1 - ts * ts), 0.62);
    float wBase = smoothstep(-0.02, small ? 0.22 : 0.10, s) * 0.75 + 0.25;
    float ax = abs(x) / max(wTip * wBase, 1e-3);
    float px = max(fwidth(x), 1e-5), along = s * L - abs(x) * W * 0.62;
    float bw = max(fwidth(along), 1e-5);
    // barbs: ~0.26 mm pitch, faded out when they get smaller than a pixel
    float pitch = small ? 0.034 : 0.027, ph = along / pitch, fade = saturate(1.5 - bw / pitch * 1.6),
          barb = (0.5 + 0.5 * cos(ph * 6.2831853)) * fade + 0.5 * (1 - fade);
    float id = floor(along / (pitch * 5)), rag = hash21(float2(id, floor(i.seed * 97) + (x > 0 ? 7 : 0)));
    float lim = 1 - (small ? 0.16 : 0.035) * rag * smoothstep(0.35, 1.0, s);
    float edgeSoft = small ? 0.22 : 0.05;
    float a = 1 - smoothstep(lim - edgeSoft, lim + px / max(wTip, 0.2), ax);
    a *= mix(1.0, smoothstep(0.15, 0.75, barb), (small ? 0.65 : 0.35) * smoothstep(1 - 3 * edgeSoft, 1.0, ax) * fade);
    // occasional split in the vane
    float sp = hash21(float2(floor(i.seed * 53), 3));
    if (flight && sp > 0.55) {
        float sa = 0.35 + 0.5 * hash11(i.seed * 31), dd = abs(along / L - sa) - 0.0016 * smoothstep(0.25, 1.0, ax);
        a *= mix(1.0, smoothstep(0.0, bw / L, dd), step(0.25, ax) * step(0.0, x * (sp > 0.8 ? 1.0 : -1.0)));
    }
    if (k > 4.5 && k < 6.5) {
        constexpr sampler fs(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear, max_anisotropy(4));
        float2 fu = float2(x * 0.5 + 0.5, s);
        a = saturate(tex.sample(fs, fu, uint(i.seed * 7.99)).a * (1 + 0.18 * tex.calculate_clamped_lod(fs, fu)));
    }
    a = saturate(a + (ign(i.pos.xy + i.seed * 37) - 0.5) * 0.22 * step(0.02, a) * step(a, 0.98));
    a *= plateVis(i.pos.xy, i.wp, f, dep);
    if (a < 0.1) discard_fragment();
    float3 v = normalize(f.eye.xyz - i.wp), n = normalize(i.n);
    bool backS = dot(n, v) < 0;
    float openW = (i.kind > 8.5 ? 1.0 : max(B.wingR[0].w, B.wingL[0].w));
    if (backS && openW > 0.15) n = -n;
    float3 tg = normalize(i.tan), bt = cross(n, tg);
    float rw = 0.030 * (1 - 0.75 * s), rx = abs(x) * W * 0.5;
    float rach = 1 - smoothstep(rw * 0.45, rw + px * W * 0.5, rx);
    float3 ng = normalize(n + bt * ((barb - 0.5) * 0.10 * sign(x)) +
                          bt * clamp(x * W * 0.5 / max(rw, 1e-3), -1.0, 1.0) * rach * (small ? 0.06 : 0.40) + bt * x * 0.10);
    float3 alb = i.col;
    float m = B.params.w;
    alb *= 0.965 + 0.07 * barb;
    if (m > 0.5) {
        if (flight) {
            alb = mix(alb, min(alb * 1.55 + 0.02, max(alb, 0.72)), smoothstep(0.55, 0.98, x) * (k < 0.5 ? 0.9 : 0.55));
            alb *= mix(1.0, 0.80, smoothstep(0.1, -0.9, x) * 0.7);
        } else
            alb *= mix(0.95, 1.07, smoothstep(0.4, 1.0, s));
        alb = mix(alb, alb * mix(0.55, 0.80, smoothstep(0.35, 0.60, alb.g)), rach * (small ? 0.10 : 0.55));
    } else
        alb = mix(alb, float3(0.80, 0.76, 0.69), rach * (small ? 0.08 : 0.45));
    if (backS || (k > 7.5 && k < 8.5)) alb = mix(alb, sqrt(alb) * 0.9, k > 8.5 ? 0.12 : 0.35); // undersides are paler
    if (wetBird) alb = soaked(alb, i.wet);
    // soft contact shadows from the feather lying on top
    float cover = small ? mix(0.74, 1.0, smoothstep(0.15, 0.80, s)) : mix(0.74, 1.0, smoothstep(0.05, 0.50, s));
    cover *= mix(small ? 0.86 : 0.72, 1.0, smoothstep(-1.0, -0.45, x)) * mix(0.90, 1.0, 1 - smoothstep(0.80, 1.0, abs(x)));
    cover = mix(cover, 1.0, 0.55 * smoothstep(0.32, 0.72, i.col.g)); // pale vanes pass light on
    float thin = flight ? 0.55 : 0.4;
    float3 c = shadePlume(i.wp, ng, n, tg, v, alb, cover, thin, i.sun, i.occ, f, B);
    if (wetBird) c += wetShine(i.wp, ng, v, i.wet * 0.7, i.sun, i.occ, f, env);
    // open wings glow when the sun is behind them
    float3 l = f.sunDir.xyz;
    float tr = saturate(-dot(n, l));
    if (tr > 0) c += alb * sqrt(alb) * f.sunCol.rgb * f.misc.x * i.sun * tr * 0.62 / M_PI_F;
    return emit(c, a, i.wp, f);
}
fragment BirdFrag quillFS(FeatherOut i [[stage_in]], constant Bird& B [[buffer(1)]], constant Frame& f [[buffer(3)]],
    texture2d_array<float> tex [[texture(0)]], texture2d<float> env [[texture(3)]], texture2d<float> dep [[texture(4)]]) {
    return quillFragment(false, i, B, f, tex, env, dep);
}
fragment BirdFrag quillWetFS(FeatherOut i [[stage_in]], constant Bird& B [[buffer(1)]], constant Frame& f [[buffer(3)]],
    texture2d_array<float> tex [[texture(0)]], texture2d<float> env [[texture(3)]], texture2d<float> dep [[texture(4)]]) {
    return quillFragment(true, i, B, f, tex, env, dep);
}

// ---------------------------------------------------------------- solid parts: under-plumage, bill, legs, eyes
struct SolidG {
    packed_float3 p;
    packed_float3 n;
    packed_float2 uv;
    uint mat, bones, weights;
    float extra;
};
struct SolidOut {
    float4 pos [[position]];
    float3 wp, n, rest, rn;
    float2 uv;
    float extra;
    uint mat [[flat]];
    float side [[flat]];
    float sun, occ;
};
vertex SolidOut solidVS(uint vid [[vertex_id]], const device SolidG* V [[buffer(0)]], constant Bird& B [[buffer(1)]],
    const device Bone* bones [[buffer(2)]], constant Frame& fr [[buffer(3)]], depth2d<float> sm [[texture(2)]],
    texture2d<float> gobo [[texture(3)]]) {
    SolidG g = V[vid];
    SkinM m = blend(bones, g.bones, g.weights);
    SolidOut o;
    float3 p = g.p;
    if (g.mat == 0) { // the down fills the space under the feathers
        float3 ax = float3(-0.45, -0.89, 0), nn = g.n;
        ax = normalize(ax - nn * dot(ax, nn) + 1e-4);
        float pull = neckStretch(bones, g.bones, g.weights, p, ax), flat = smoothstep(0.02, 0.22, pull),
              hd = smoothstep(7.6, 8.6, p.y);
        p += float3(g.n) *
                 (mix(B.params.x * 0.22, B.tailP.w * 0.022, hd) +
                     0.06 * smoothstep(5.4, 6.8, p.y) * (1 - smoothstep(7.9, 8.8, p.y))) *
                 (1 - 0.62 * flat) +
             float3(g.n) * 0.30 * smoothstep(0.0, 0.14, -pull) * (1 - smoothstep(7.8, 8.8, p.y));
    }
    o.wp = m.r * p + m.t;
    o.n = normalize(m.r * float3(g.n));
    o.rest = g.p;
    o.rn = g.n;
    o.uv = g.uv;
    o.mat = g.mat;
    o.extra = g.extra;
    o.side = g.p.z > 0 ? 1 : -1;
    o.pos = fr.viewProj * float4(o.wp, 1);
    o.sun = 0;
    o.occ = 1;
    if (g.mat == 0) {
        o.sun = goboAt(o.wp, fr, gobo) * sunShadowV(o.wp, o.n, fr, sm, 0.0018, 0.0024);
        o.occ = sphereOcc(B.occ, 8, o.wp + o.n * 0.004, o.n);
    }
    return o;
}
/// Waxy keratin and skin: wrapped diffuse with a red-shifted terminator plus a dielectric highlight.
static float3 shadeSkin(float3 wp, float3 n, float3 ng, float3 v, float3 alb, float3 sss, float rough, float specK,
    constant Frame& f, constant Bird& B, depth2d<float> sm, texture2d<float> gobo, texture2d<float> env, float2 px, float ao) {
    float3 l = f.sunDir.xyz;
    float g = goboAt(wp, f, gobo) * f.misc.x, sh = sunShadow(wp, ng, f, sm, px, 0.0007, 0.0007), nl = dot(n, l);
    float3 wr = sss * 0.55, d = saturate((nl + wr) / (1 + wr)) / (1 + wr);
    float3 E = f.sunCol.rgb * g;
    float3 c = alb * E * d * mix(sh, 1.0, 0.12 * sss) / M_PI_F;
    float back = pow(saturate(dot(-v, l) * 0.5 + 0.5), 4.0);
    c += alb * sss * E * back * 0.10 * mix(sh, 1.0, 0.5);
    float3 h = normalize(l + v);
    float nv = saturate(dot(n, v)) + 1e-3, a = rough * rough, F = 0.04 + 0.96 * pow(1 - saturate(dot(v, h)), 5.0);
    c += E * sh * saturate(nl) * F * ggx(saturate(dot(n, h)), a) * 0.25 / max(0.25, max(nv, 0.2)) * specK;
    float occ = sphereOcc(B.occ, 8, wp + ng * 0.003, ng);
    c += alb * shIrr(f.sh, normalize(mix(n, ng, 0.4))) * f.misc.y * mix(occ, 1.0, 0.3) * ao;
    float Fv = 0.04 + 0.5 * pow(1 - nv, 5.0);
    c += envL(env, reflect(-v, n), rough * 7) * f.misc.y * Fv * specK * mix(occ, 1.0, 0.2) * ao;
    return c;
}
/// What sets the skin-like materials apart; `shadeSkin` lights all of them.
struct SkinLook {
    float3 alb, sss;
    float rough, specK, ao;
};
fragment BirdFrag solidFS(SolidOut i [[stage_in]], constant Bird& B [[buffer(1)]], constant Frame& f [[buffer(3)]],
    depth2d<float> sm [[texture(1)]], texture2d<float> gobo [[texture(2)]], texture2d<float> env [[texture(3)]],
    texture2d<float> dep [[texture(4)]]) {
    float vis = plateVis(i.pos.xy, i.wp, f, dep);
    if (vis < 0.02) discard_fragment();
    float3 v = normalize(f.eye.xyz - i.wp), n = normalize(i.n), ng = n;
    if (dot(n, v) < 0 && i.mat != 6) {
        if (i.mat == 0)
            n = normalize(n + v * (0.02 - dot(n, v)));
        else {
            n = -n;
            ng = n;
        }
    }
    float3 p = i.rest;
    SkinLook s;
    switch (i.mat) {
    case 0: { // dense down below the feather tips
        float3 alb = soaked(plumage(p, B.params.w, 0.5), B.params.y);
        float k = vnoise3(p * 26) - 0.5;
        n = normalize(
            n + mix(0.30, 0.05, smoothstep(7.4, 8.4, p.y)) * float3(k, vnoise3(p * 26 + 7) - 0.5, vnoise3(p * 26 + 13) - 0.5));
        float3 c = shadePlume(i.wp, n, ng, normalize(cross(ng, float3(0, 0, 1)) + 1e-3), v, alb * 0.97,
            mix(0.84, 0.95, smoothstep(7.4, 8.4, p.y)), 0.3, i.sun, i.occ, f, B);
        return emit(c, vis, i.wp, f);
    }
    case 1: { // bill: deep rose at the base fading to pearly pink at tip and cutting edges
        float t = i.uv.x, up = i.extra < 0.5 ? 1.0 : 0.0, j = abs(i.uv.y * 2 - 1);
        float tom = smoothstep(0.62, 1.0, j);
        float3 deep = srgb2lin(float3(0.830, 0.215, 0.270)), mid = srgb2lin(float3(0.905, 0.385, 0.420)),
               pale = srgb2lin(float3(0.965, 0.715, 0.700));
        if (isCream(B.params.w)) { // paler than in the other varieties
            deep = srgb2lin(float3(0.880, 0.395, 0.425));
            mid = srgb2lin(float3(0.925, 0.525, 0.535));
            pale = srgb2lin(float3(0.970, 0.775, 0.755));
        }
        if (up < 0.5) {
            deep = mix(deep, mid, 0.35);
        }
        float g = t + 0.16 * tom + 0.10 * (vnoise3(p * float3(2.5, 5, 5)) - 0.5);
        float3 alb = mix(deep, mid, smoothstep(0.12, 0.55, g));
        alb = mix(alb, pale, smoothstep(0.50, 1.02, g) * 0.85);
        alb = mix(alb, pale, tom * smoothstep(0.1, 0.5, t) * 0.35);
        float st = vnoise3(p * float3(9, 60, 60)) - 0.5;
        alb *= 1 + 0.10 * st;
        float line = smoothstep(0.965, 1.0, j);
        alb *= mix(1.0, 0.45, line * 0.8);
        n = normalize(n +
                      0.05 * float3(vnoise3(p * float3(14, 70, 70)) - 0.5, vnoise3(p * float3(14, 70, 70) + 9) - 0.5,
                                 vnoise3(p * float3(14, 70, 70) + 17) - 0.5) +
                      0.03 * float3(vnoise3(p * 120) - 0.5));
        float ao = mix(0.55, 1.0, smoothstep(0.0, 0.16, t));
        s = {alb, float3(1.0, 0.42, 0.36), 0.36, 1.0, ao};
        break;
    }
    case 2: { // scaled legs and toes
        float a = i.uv.x, y = i.uv.y;
        float front = smoothstep(0.30, 0.20, min(a, 1 - a));
        float sc = y / mix(0.075, 0.155, front) + (front < 0.5 ? floor(a * 9) * 0.5 : 0), fr = fract(sc),
              gap = smoothstep(0.0, 0.16, fr) * smoothstep(1.0, 0.86, fr);
        float3 alb = mix(srgb2lin(float3(0.905, 0.600, 0.580)), srgb2lin(float3(0.845, 0.460, 0.460)), vnoise3(p * 5));
        alb *= mix(0.72, 1.0, gap) * (0.94 + 0.12 * hash11(floor(sc) * 3.1));
        alb = mix(alb, srgb2lin(float3(0.93, 0.66, 0.62)), 0.35 * (1 - front));
        float3 ax = normalize(cross(n, float3(0, 0, 1)) + 1e-4);
        n = normalize(n + ax * (smoothstep(0.86, 1.0, fr) - smoothstep(0.16, 0.0, fr)) * 0.22 * front);
        s = {alb, float3(1.0, 0.45, 0.38), 0.44, 0.8, 1};
        break;
    }
    case 3: {
        float t = i.uv.y;
        float3 alb = mix(srgb2lin(float3(0.87, 0.60, 0.57)), srgb2lin(float3(0.80, 0.70, 0.64)), smoothstep(0.1, 0.8, t));
        s = {alb, float3(1.0, 0.6, 0.5), 0.32, 1.0, 1};
        break;
    }
    case 4: { // red orbital ring with tiny papillae
        float gr = vnoise3(p * 46), g2 = vnoise3(p * 90 + 3);
        float3 alb = srgb2lin(float3(0.815, 0.300, 0.325)) * (0.78 + 0.32 * gr);
        alb = mix(alb, srgb2lin(float3(0.90, 0.56, 0.55)), 0.45 * smoothstep(0.50, 0.9, gr));
        alb *= 0.75 + 0.25 * i.extra;
        alb *= mix(1.0, 0.55, smoothstep(0.55, 1.0, cos(i.uv.y)));
        n = normalize(n +
                      0.55 * float3(vnoise3(p * 46 + float3(0.4, 0, 0)) - gr, vnoise3(p * 46 + float3(0, 0.4, 0)) - gr,
                                 vnoise3(p * 46 + float3(0, 0, 0.4)) - gr) +
                      0.25 * float3(g2 - 0.5));
        s = {alb, float3(1.0, 0.42, 0.38), 0.50, 0.6, 0.9};
        break;
    }
    case 5: { // dark glossy eye: refracted iris under a wet cornea
        float r = length(i.uv), pup = smoothstep(0.58, 0.50, r);
        float3 iris = mix(float3(0.022, 0.010, 0.007), float3(0.009, 0.005, 0.004), smoothstep(0.5, 0.85, r));
        float3 pupil = float3(0.0035);
        if (B.params.w < 0.5) iris *= float3(1.25, 0.95, 0.9);
        if (isCream(B.params.w)) { // hardly any pigment: the blood shows through
            iris = mix(float3(0.150, 0.018, 0.014), float3(0.062, 0.010, 0.010), smoothstep(0.5, 0.85, r));
            pupil = float3(0.046, 0.0045, 0.0055);
        }
        float3 alb = mix(iris * (0.7 + 0.6 * vnoise2(float2(atan2(i.uv.y, i.uv.x) * 14, r * 6))), pupil, pup);
        float g = goboAt(i.wp, f, gobo) * f.misc.x, sh = sunShadow(i.wp, ng, f, sm, i.pos.xy, 0.0012, 0.0008);
        float3 l = f.sunDir.xyz;
        float3 c = alb * (f.sunCol.rgb * g * sh * saturate(dot(n, l)) / M_PI_F + shIrr(f.sh, n) * f.misc.y);
        float nv = saturate(dot(n, v)), F = 0.026 + 0.974 * pow(1 - nv, 5.0);
        float3 R = reflect(-v, n);
        float ringOcc = smoothstep(1.02, 0.80, r);
        c += envL(env, R, 1.0) * f.misc.y * F * 1.25 * ringOcc;
        float3 h = normalize(l + v);
        c += f.sunCol.rgb * g * sh * ggx(saturate(dot(n, h)), 0.0075) * 0.020 * 0.25;
        return emit(c, vis, i.wp, f);
    }
    case 6: { // eyelids close from below and above
        float b = i.side > 0 ? B.lids.x : B.lids.y;
        float2 q = i.uv;
        float lo = mix(-1.15, 0.30, b) + 0.10 * q.x * q.x * b, hi = mix(1.15, 0.36, b) - 0.06 * q.x * q.x;
        if (q.y > lo && q.y < hi) discard_fragment();
        if (b < 0.02) discard_fragment();
        float3 skin = srgb2lin(isSakura(B.params.w) ? float3(0.52, 0.44, 0.44) : float3(0.80, 0.62, 0.60));
        float3 alb = mix(skin, plumage(float3(2.9, 9.6, 1.0), B.params.w, 0.5), 0.45);
        float e = min(abs(q.y - lo), abs(q.y - hi));
        alb = mix(srgb2lin(float3(0.86, 0.36, 0.36)), alb, smoothstep(0.02, 0.14, e));
        alb *= 0.94 + 0.05 * sin(q.y * 34 + 1.5 * sin(q.x * 9)) + 0.05 * vnoise2(q * 22);
        s = {alb, float3(0.8, 0.5, 0.45), 0.55, 0.5, 0.9};
        break;
    }
    default: {
        s = {srgb2lin(float3(0.62, 0.22, 0.22)), float3(1, 0.4, 0.4), 0.45, 0.6, 0.30};
        break;
    }
    }
    // One call for all materials: the compiler inlines it, and with a copy in every case this function was too big for the GPU compiler
    // of the M3, M4 and M5. It crashed with "Failed to encode", and the screen stayed black.
    float3 c = shadeSkin(i.wp, n, ng, v, s.alb, s.sss, s.rough, s.specK, f, B, sm, gobo, env, i.pos.xy, s.ao);
    return emit(c, vis, i.wp, f);
}

// ---------------------------------------------------------------- shadow casters
struct DepthOut {
    float4 pos [[position]];
};
vertex DepthOut solidShadowVS(uint vid [[vertex_id]], const device SolidG* V [[buffer(0)]], constant Bird& B [[buffer(1)]],
    const device Bone* bones [[buffer(2)]], constant Frame& fr [[buffer(3)]]) {
    SolidG g = V[vid];
    SkinM m = blend(bones, g.bones, g.weights);
    float3 p = g.p;
    if (g.mat == 0) p += float3(g.n) * (0.05 + B.params.x * 0.16);
    DepthOut o;
    o.pos = fr.shadowVP * float4(m.r * p + m.t, 1);
    if (g.mat == 6) o.pos = float4(2, 2, 2, 1);
    return o;
}
struct QDepthOut {
    float4 pos [[position]];
    float2 uv;
    float kind [[flat]];
};
vertex QDepthOut quillShadowVS(uint vid [[vertex_id]], uint iid [[instance_id]], const device QuillG* Q [[buffer(0)]],
    constant Bird& B [[buffer(1)]], const device Bone* bones [[buffer(2)]], constant Frame& fr [[buffer(3)]],
    texture2d<float> bedP [[texture(0)]], texture2d<float> bedN [[texture(1)]]) {
    QuillG q = Q[iid];
    int r = int(vid) / QCOLS, c = int(vid) % QCOLS;
    float s = float(r) / float(QROWS - 1), x = float(c) / float(QCOLS - 1) * 2 - 1;
    float3 pl;
    float3 p = quillPos(q, B, bedP, bedN, s, x, pl);
    SkinM M;
    if (q.d.w > 0.5)
        M = blend(bones, 8, 255);
    else
        M = neckSkin(bones, pl.z);
    float3 wp = M.r * p + M.t;
    QDepthOut o;
    o.pos = fr.shadowVP * float4(wp, 1);
    o.uv = float2(x, s);
    o.kind = q.b.w;
    return o;
}
fragment void quillShadowFS(QDepthOut i [[stage_in]]) {
    float ts = saturate((i.uv.y - 0.80) / 0.20);
    if (abs(i.uv.x) > sqrt(max(0.0, 1 - ts * ts))) discard_fragment();
}

// ---------------------------------------------------------------- feather texture synthesis
/// rgba = barb tone, lateral normal, longitudinal normal, coverage
kernel void makeFeather(uint3 id [[thread_position_in_grid]], texture2d_array<float, access::write> out [[texture(0)]]) {
    float2 sz = float2(out.get_width(), out.get_height());
    float4 acc = 0;
    float v = float(id.z);
    for (int sy = 0; sy < 3; sy++)
        for (int sx = 0; sx < 3; sx++) {
            float2 uv = (float2(id.xy) + (float2(sx, sy) + 0.5) / 3) / sz;
            float x = uv.x * 2 - 1, s = uv.y, ax = abs(x), sd = x > 0 ? 1.0 : 0.0;
            float curve = 0.05 * (hash11(v * 3.3) - 0.5) * s * s;
            x += curve;
            ax = abs(x);
            // barbs leave the shaft and sweep towards the tip
            float s0 = s - 0.34 * pow(ax, 1.15), n = 44, bi = floor(s0 * n), bf = fract(s0 * n) - 0.5;
            float r1 = hash21(float2(bi, v * 7 + sd * 3)), r2 = hash21(float2(bi + 31, v * 5 + sd));
            float env = s0 < 0.02
                            ? 0.0
                            : pow(saturate(1 - pow(saturate((s0 - 0.02) / 0.84), 1.9)), 0.80) * smoothstep(0.0, 0.25, s0 + 0.10);
            float reach = env * (0.72 + 0.36 * r1);
            float q = ax / max(reach, 1e-3);
            float duty = mix(0.52, 0.10, smoothstep(0.35, 1.02, q));
            float wob = 0.22 * (r2 - 0.5) * q;
            float a = smoothstep(duty + 0.13, duty - 0.05, abs(bf + wob));
            a = mix(1.0, a, smoothstep(0.22, 0.62, q));
            a *= smoothstep(1.06, 0.62, q);
            a *= smoothstep(0.0, 0.03, s0);
            float shaft = smoothstep(0.030, 0.012, ax) * step(s, 0.86);
            a = max(a, shaft * 0.9);
            a *= smoothstep(1.0, 0.985, s) * smoothstep(1.0, 0.97, ax);
            float tone = 0.5 + 0.30 * (r1 - 0.5) + 0.22 * cos(bf * 6.283) - 0.10 * shaft;
            acc += float4(tone, 0.5 + 0.28 * sin(bf * 6.283) * (sd * 2 - 1) + 0.12 * (r2 - 0.5), 0.5 + 0.22 * sin(bf * 6.283), a);
        }
    out.write(acc / 9, id.xy, id.z);
}

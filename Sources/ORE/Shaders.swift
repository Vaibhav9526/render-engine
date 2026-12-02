enum Shaders {
    /// Compiled at runtime with `makeLibrary(source:)`, so the package builds without the offline `metal` tool.
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    // ---- Stroke time map -------------------------------------------------------------------------
    // Each stroke is rasterised ONCE into a two-channel map:
    //   r = how far along the pen path (0...1) when the pen first touches this pixel
    //   g = 1 - coverage (so min-blending keeps the strongest coverage)
    // Animating the stroke afterwards costs one uniform: progress.

    struct Seg { float2 a; float2 b; float ta; float tb; float wa; float wb; };
    struct MapU { float2 origin; float2 mapSize; float pxPerPt; float pad; };
    struct MapOut { float4 position [[position]]; uint seg [[flat]]; float2 pt; };

    vertex MapOut map_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                             constant MapU& u [[buffer(0)]], constant Seg* segs [[buffer(1)]]) {
        Seg s = segs[iid];
        float pad = max(s.wa, s.wb) + 2.0 / u.pxPerPt;
        float2 lo = min(s.a, s.b) - pad, hi = max(s.a, s.b) + pad;
        float2 c = float2((vid & 1u) ? hi.x : lo.x, (vid & 2u) ? hi.y : lo.y);
        float2 texel = (c - u.origin) * u.pxPerPt;
        MapOut o;
        o.position = float4(texel.x / u.mapSize.x * 2.0 - 1.0, 1.0 - texel.y / u.mapSize.y * 2.0, 0.0, 1.0);
        o.seg = iid;
        o.pt = c;
        return o;
    }

    fragment float2 map_fragment(MapOut in [[stage_in]], constant MapU& u [[buffer(0)]],
                                 constant Seg* segs [[buffer(1)]]) {
        Seg s = segs[in.seg];
        float2 ab = s.b - s.a;
        float l2 = dot(ab, ab);
        float t = l2 > 1e-10 ? clamp(dot(in.pt - s.a, ab) / l2, 0.0, 1.0) : 0.0;
        float d = distance(in.pt, s.a + ab * t);
        float hw = mix(s.wa, s.wb, t);
        float cov = saturate((hw - d) * u.pxPerPt + 0.5);
        if (cov <= 0.0) discard_fragment();
        return float2(mix(s.ta, s.tb, t), 1.0 - cov);
    }

    struct CompU { float4 rect; float2 viewSize; float2 pad0; float4 color; float progress; float soft; float2 pad1; };
    struct CompOut { float4 position [[position]]; float2 uv; };

    vertex CompOut comp_vertex(uint vid [[vertex_id]], constant CompU& u [[buffer(0)]]) {
        float2 c = float2(vid & 1u, (vid >> 1u) & 1u);
        float2 p = u.rect.xy + c * u.rect.zw;
        CompOut o;
        o.position = float4(p.x / u.viewSize.x * 2.0 - 1.0, 1.0 - p.y / u.viewSize.y * 2.0, 0.0, 1.0);
        o.uv = c;
        return o;
    }

    fragment float4 comp_fragment(CompOut in [[stage_in]], constant CompU& u [[buffer(0)]],
                                  texture2d<float> map [[texture(0)]]) {
        constexpr sampler s(filter::nearest, address::clamp_to_edge);
        float2 m = map.sample(s, in.uv).rg;
        float cov = 1.0 - m.g;
        float shown = 1.0 - smoothstep(u.progress, u.progress + u.soft, m.r);
        float alpha = cov * shown * u.color.a;
        return float4(u.color.rgb * alpha, alpha);
    }

    // ---- Guiding cursor ----------------------------------------------------------------------------
    // A pointer arrow whose tip sits exactly on `pos`, with a white keyline and a soft shadow.

    struct CursorU { float2 pos; float2 viewSize; float4 color; float alpha; float scale; float2 pad; };
    struct CursorOut { float4 position [[position]]; float2 local; };

    vertex CursorOut cursor_vertex(uint vid [[vertex_id]], constant CursorU& u [[buffer(0)]]) {
        float2 c = float2(vid & 1u, (vid >> 1u) & 1u);
        float2 local = mix(float2(-12.0, -12.0), float2(44.0, 52.0), c) * u.scale;
        float2 p = u.pos + local;
        CursorOut o;
        o.position = float4(p.x / u.viewSize.x * 2.0 - 1.0, 1.0 - p.y / u.viewSize.y * 2.0, 0.0, 1.0);
        o.local = local / u.scale;
        return o;
    }

    static float sd_triangle(float2 p, float2 a, float2 b, float2 c) {
        float2 e0 = b - a, e1 = c - b, e2 = a - c;
        float2 v0 = p - a, v1 = p - b, v2 = p - c;
        float2 pq0 = v0 - e0 * clamp(dot(v0, e0) / dot(e0, e0), 0.0, 1.0);
        float2 pq1 = v1 - e1 * clamp(dot(v1, e1) / dot(e1, e1), 0.0, 1.0);
        float2 pq2 = v2 - e2 * clamp(dot(v2, e2) / dot(e2, e2), 0.0, 1.0);
        float s = sign(e0.x * e2.y - e0.y * e2.x);
        float2 d = min(min(float2(dot(pq0, pq0), s * (v0.x * e0.y - v0.y * e0.x)),
                           float2(dot(pq1, pq1), s * (v1.x * e1.y - v1.y * e1.x))),
                       float2(dot(pq2, pq2), s * (v2.x * e2.y - v2.y * e2.x)));
        return -sqrt(d.x) * sign(d.y);
    }

    fragment float4 cursor_fragment(CursorOut in [[stage_in]], constant CursorU& u [[buffer(0)]]) {
        const float2 a = float2(0.0, 0.0), b = float2(0.0, 25.0), c = float2(17.0, 18.0);
        float d = sd_triangle(in.local, a, b, c);
        float fill = 1.0 - smoothstep(-0.5, 0.5, d);
        float keyline = 1.0 - smoothstep(-0.5, 0.5, d - 1.8);
        float ds = sd_triangle(in.local - float2(1.5, 3.0), a, b, c);
        float shadow = (1.0 - smoothstep(-1.0, 6.0, ds)) * 0.28;
        float4 r = float4(0.0, 0.0, 0.0, shadow);
        r = float4(float3(1.0) * keyline, keyline) + r * (1.0 - keyline);
        r = float4(u.color.rgb * fill, fill) + r * (1.0 - fill);
        return r * u.alpha;
    }

    // ---- 3D parts --------------------------------------------------------------------------------

    struct U3 { float4x4 mvp; float4x4 model; float4 color; float4 light; float4 eye; };
    struct O3 { float4 position [[position]]; float3 n; float3 wp; };

    vertex O3 v3(uint vid [[vertex_id]], const device float* verts [[buffer(0)]], constant U3& u [[buffer(1)]]) {
        float3 p = float3(verts[vid * 6 + 0], verts[vid * 6 + 1], verts[vid * 6 + 2]);
        float3 n = float3(verts[vid * 6 + 3], verts[vid * 6 + 4], verts[vid * 6 + 5]);
        O3 o;
        o.position = u.mvp * float4(p, 1.0);
        o.n = (u.model * float4(n, 0.0)).xyz;
        o.wp = (u.model * float4(p, 1.0)).xyz;
        return o;
    }

    fragment float4 f3(O3 in [[stage_in]], constant U3& u [[buffer(1)]]) {
        float3 n = normalize(in.n);
        float3 l = normalize(u.light.xyz);
        float3 v = normalize(u.eye.xyz - in.wp);
        float ndl = dot(n, l);
        float diffuse = max(ndl, 0.0);
        float hemi = 0.5 + 0.5 * n.y;
        float3 base = u.color.rgb;
        float3 ambient = mix(base * 0.35, base * 0.60 + float3(0.05, 0.06, 0.09), hemi);
        float3 h = normalize(l + v);
        float spec = pow(max(dot(n, h), 0.0), 48.0) * 0.35;
        float rim = pow(1.0 - max(dot(n, v), 0.0), 3.0) * 0.18;
        float3 c = ambient + base * (diffuse * 0.75 + u.light.w) + spec + rim;
        c = c / (1.0 + 0.15 * c);
        float a = u.color.a;
        return float4(c * a, a);
    }
    """
}

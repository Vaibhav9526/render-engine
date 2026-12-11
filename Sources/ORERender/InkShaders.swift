enum InkShaders {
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

    struct DashMapOut { float2 map [[color(0)]]; float distance [[depth(any)]]; };

    fragment DashMapOut dash_map(MapOut in [[stage_in]], constant Seg* segs [[buffer(1)]]) {
        Seg s = segs[in.seg];
        float2 ab = s.b - s.a;
        float t = saturate(dot(in.pt - s.a, ab) / max(dot(ab, ab), 1e-8));
        float d = distance(in.pt, mix(s.a, s.b, t));
        if (d >= max(s.wa, s.wb) + 1.5) discard_fragment();
        return {float2(mix(s.ta, s.tb, t), d), d / 6.0};
    }

    struct CompU { float4 rect; float2 viewSize; float2 offset; float4 color; float progress; float soft; float dashLength; float dashPhase; float dashRadius; float dashKeyline; };
    struct CompOut { float4 position [[position]]; float2 uv; };

    vertex CompOut comp_vertex(uint vid [[vertex_id]], constant CompU& u [[buffer(0)]]) {
        float2 c = float2(vid & 1u, (vid >> 1u) & 1u);
        float2 p = u.rect.xy + c * u.rect.zw - u.offset;
        CompOut o;
        o.position = float4(p.x / u.viewSize.x * 2.0 - 1.0, 1.0 - p.y / u.viewSize.y * 2.0, 0.0, 1.0);
        o.uv = c;
        return o;
    }

    fragment float4 comp_fragment(CompOut in [[stage_in]], constant CompU& u [[buffer(0)]],
                                  texture2d<float> map [[texture(0)]]) {
        constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
        constexpr sampler linear(filter::linear, address::clamp_to_edge);
        float field = map.sample(linear, in.uv).g;
        float onset = map.sample(nearest, in.uv).r;
        float cov = 1.0 - field;
        float halo = 0;
        if (u.dashLength > 0.0) {
            float s = onset * u.dashLength - u.dashPhase;
            float local = abs(fract((s + 2.5) / 12.0) * 12.0 - 6.0);
            float cap = max(0.0, local - (3.5 - u.dashRadius));
            float edge = length(float2(field, cap)) - u.dashRadius;
            float aa = max(fwidth(in.uv.x) * u.rect.z, 0.25);
            cov = saturate(0.5 - edge / aa);
            halo = u.dashKeyline * 0.42 * saturate(0.5 - (edge - 0.65) / aa);
        }
        float shown = 1.0 - smoothstep(u.progress, u.progress + u.soft, onset);
        float alpha = cov * shown * u.color.a;
        halo *= shown * (1.0 - alpha);
        float tone = u.color.b > u.color.r ? 1.0 : 0.02;
        return float4(u.color.rgb * alpha + tone * halo, alpha + halo);
    }

    // Handwritten label text: the plain reveal plus a heavier pen. `pen.x` is the pen position in reveal units, `pen.y` how far
    // behind it ink is still drawn heavier, `pen.z` the strength (0 turns it off).
    fragment float4 ink_note(CompOut in [[stage_in]], constant CompU& u [[buffer(0)]], constant float3& pen [[buffer(1)]],
                             texture2d<float> map [[texture(0)]]) {
        constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
        constexpr sampler linear(filter::linear, address::clamp_to_edge);
        float field = map.sample(linear, in.uv).g;
        float onset = map.sample(nearest, in.uv).r;
        float cov = 1.0 - field;
        float fresh = pen.z * (1.0 - smoothstep(0.0, max(pen.y, 1e-4), pen.x - onset));
        cov = saturate(cov + fresh * 0.55 * smoothstep(0.02, 0.5, cov));
        float shown = 1.0 - smoothstep(u.progress, u.progress + u.soft, onset);
        float alpha = cov * shown * u.color.a;
        // A thin white border round the written letters, so a label reads on any screen: the letters' coverage a little way off,
        // counted only for letters the pen has already written.
        // A hair-thin keyline in the opposite tone (dark round white letters, white round dark ones), as in the reference.
        float2 texel = 1.0 / float2(map.get_width(), map.get_height());
        float border = 0;
        for (int i = 0; i < 8; i++) {
            float a = float(i) * 0.785398;
            float2 at = in.uv + float2(cos(a), sin(a)) * texel * 1.1;
            float near = 1.0 - map.sample(linear, at).g;
            float written = 1.0 - smoothstep(u.progress, u.progress + u.soft, map.sample(nearest, at).r);
            border = max(border, saturate(near) * written);
        }
        border *= 0.55 * u.color.a;
        float3 tone = dot(u.color.rgb, float3(0.299, 0.587, 0.114)) > 0.5 ? float3(0.06) : float3(1.0);
        return float4(u.color.rgb * alpha + tone * border * (1.0 - alpha), alpha + border * (1.0 - alpha));
    }

    struct InkLeader { float2 start; float2 end; float4 color; };

    fragment float4 ink_leader(CompOut in [[stage_in]], constant CompU& quad [[buffer(0)]],
                               constant InkLeader& runner [[buffer(1)]]) {
        float2 p = quad.rect.xy + in.uv * quad.rect.zw - runner.start;
        float2 d = runner.end - runner.start;
        float t = saturate(dot(p, d) / max(dot(d, d), 1e-5));
        float edge = min(length(p - d * t) - 0.5, abs(length(p) - 3.2) - 0.8);   // the line, and a small hollow ring on the part
        float aa = max(length(fwidth(p)), 0.001);
        float alpha = saturate(0.5 - edge / aa) * runner.color.a;
        // A thin keyline in the opposite tone round the leader and its dot (dark round a white line, as in the reference).
        float halo = saturate(0.5 - (edge - 0.9) / aa) * 0.6 * runner.color.a;
        float3 tone = dot(runner.color.rgb, float3(0.299, 0.587, 0.114)) > 0.5 ? float3(0.06) : float3(1.0);
        return float4(alpha * runner.color.rgb + tone * (1 - alpha) * halo, alpha + halo * (1 - alpha));
    }

    fragment float4 ink_backdrop(CompOut in [[stage_in]], constant CompU& u [[buffer(0)]],
                                 texture2d<float> image [[texture(0)]]) {
        constexpr sampler linear(filter::linear, address::clamp_to_edge);
        return image.sample(linear, in.uv) * u.progress;
    }

    """
}

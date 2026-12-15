enum PaperShaders {
    static let source = """
    struct PaperInkU { float2 origin; uint effect; uint modulation; };
    struct PaperShapeU {
        float4 base;
        float4 accent;
        float2 size;
        float radius;
        float elapsed;
        uint kind;
        uint board;
        uint wash;
        float header;
    };

    static float paper_hash(int2 cell, uint seed) {
        uint h = uint(cell.x) * 0x9e3779b9u ^ uint(cell.y) * 0x85ebca6bu ^ seed;
        h = (h ^ (h >> 16)) * 0x7feb352du;
        h = (h ^ (h >> 15)) * 0x846ca68bu;
        return float((h ^ (h >> 16)) & 0xffffu) / 65535.0;
    }

    static float paper_noise(float2 p, uint seed) {
        int2 cell = int2(floor(p));
        float2 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float a = mix(paper_hash(cell, seed), paper_hash(cell + int2(1, 0), seed), f.x);
        float b = mix(paper_hash(cell + int2(0, 1), seed), paper_hash(cell + int2(1, 1), seed), f.x);
        return mix(a, b, f.y);
    }

    static float paper_fractal(float2 p, uint seed) {
        return (2.0 * paper_noise(p, seed) + paper_noise(p * 2.0, seed)) / 3.0;
    }

    fragment float4 paper_ink(CompOut in [[stage_in]], constant CompU& u [[buffer(0)]],
                              constant PaperInkU& style [[buffer(1)]], texture2d<float> map [[texture(0)]]) {
        constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
        float2 m = map.sample(nearest, in.uv).rg;
        float coverage = 1.0 - m.g;
        float shown;
        if (style.effect == 1u) {
            float2 p = style.origin + in.uv * u.rect.zw;
            coverage *= saturate(1.1 - 1.2 * paper_noise(p * 0.9, 7u));
            shown = 1.0 - smoothstep(u.progress, u.progress + u.soft, m.r);
        } else {
            float edge = max(fwidth(in.uv.x), 1e-5);
            shown = saturate((u.progress - in.uv.x) / edge);
        }
        float alpha = coverage * shown * u.color.a;
        if (style.modulation != 0u) {
            return float4(mix(float3(1.0), u.color.rgb, alpha), 1.0);
        }
        return float4(u.color.rgb * alpha, alpha);
    }

    static float paper_rounded_rect(float2 local, float2 size, float radius) {
        float2 q = abs(local - size * 0.5) - size * 0.5 + radius;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    }

    fragment float4 paper_shape(CompOut in [[stage_in]], constant CompU& u [[buffer(0)]],
                                constant PaperShapeU& style [[buffer(1)]]) {
        float2 p = (in.uv - 0.5) * u.rect.zw + style.size * 0.5;
        float aa = u.soft;
        float distance = paper_rounded_rect(p, style.size, style.radius);
        float3 rgb = style.base.rgb;
        float alpha;

        if (style.kind == 4u) {
            float radius = style.radius;
            float windowEdge = paper_rounded_rect(p, style.size, radius);
            float inside = saturate(0.5 - windowEdge / aa);
            float header = saturate((style.header - p.y) / aa);
            rgb = mix(rgb, style.accent.rgb, header);
            if (style.board != 0u && p.y > style.header) {
                float2 cell = abs(fract((p - float2(0, style.header)) / 18.0 + 0.5) - 0.5) * 18.0;
                float d = style.board == 1u ? min(cell.x, cell.y) - 0.32 : length(cell) - 0.85;
                rgb = mix(rgb, float3(0.36, 0.44, 0.53), (style.board == 1u ? 0.10 : 0.23) * saturate(0.5 - d / aa));
            }
            return float4(rgb * inside, inside);
        } else if (style.kind == 0u) {
            float inside = saturate(0.5 - distance / aa);
            float header = saturate((style.header - p.y) / aa);
            rgb = mix(rgb, style.accent.rgb, style.accent.a * header);

            const float inset = 24.0;
            float2 boardLo = float2(inset, style.header + inset);
            float2 boardHi = style.size - inset;
            if (style.board != 0u && all(p >= boardLo) && all(p <= boardHi)) {
                const float step = 16.0;
                float phase = style.board == 1u ? 0.5 : 0.0;
                float2 cell = abs(fract((p - boardLo) / step + phase) - 0.5) * step;
                float detail = style.board == 1u ? min(cell.x, cell.y) - 0.4 : length(cell) - 0.85;
                rgb = mix(rgb, float3(0.38, 0.34, 0.30), 0.24 * saturate(0.5 - detail / aa));
            }
            float border = saturate(0.5 + (distance + 0.8) / aa);
            rgb = mix(rgb, style.accent.rgb, 0.18 * border);
            alpha = inside * u.progress;
            return float4(rgb * alpha, alpha);   // no drop shadow under cards
        } else if (style.kind == 1u) {
            float fillDistance = distance;
            if (style.wash != 0u) {
                float2 q = p * 0.035;
                float2 noise = float2(paper_fractal(q, 3u), paper_fractal(q + float2(19.0, 31.0), 3u));
                fillDistance = paper_rounded_rect(p + (noise - 0.5) * 3.5, style.size, style.radius);
            }

            float outlineAlpha = style.accent.a * saturate(0.5 + (0.75 - abs(distance)) / aa);
            outlineAlpha *= saturate(style.elapsed / 0.18);
            float delay = style.accent.a > 0.0 ? 0.18 : 0.0;
            float fillAlpha = style.base.a * saturate(0.5 - fillDistance / aa);
            fillAlpha *= saturate((style.elapsed - delay) / 0.35);
            return float4(style.accent.rgb * outlineAlpha + rgb * fillAlpha * (1.0 - outlineAlpha),
                          outlineAlpha + fillAlpha * (1.0 - outlineAlpha));
        } else if (style.kind == 2u) {
            float pop = saturate(style.elapsed / 0.25);
            float expansion = 1.0 - pow(1.0 - pop, 3.0);
            distance = length(p - style.size * 0.5) - style.radius * expansion;
            alpha = style.base.a * pop * saturate(0.5 - distance / aa);
        } else {
            alpha = style.base.a * u.progress * saturate(0.5 - distance / aa);
        }
        return float4(rgb * alpha, alpha);
    }
    """
}

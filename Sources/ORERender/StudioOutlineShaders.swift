extension StudioShaders {
    static let outline = """
    struct InkFrame { float opacity; uint hasTransparency; };
    constant int2 neighbors[] = {{-1,0}, {1,0}, {0,-1}, {0,1}, {-1,-1}, {1,-1}, {-1,1}, {1,1}};

    fragment uint studio_id(constant uint& id [[buffer(0)]]) { return id; }

    fragment float4 studio_resolve(float4 position [[position]], texture2d<float> source [[texture(0)]]) {
        uint2 p = 2 * uint2(position.xy);
        return 0.25 * (source.read(p) + source.read(p + uint2(1, 0))
                     + source.read(p + uint2(0, 1)) + source.read(p + uint2(1, 1)));
    }

    fragment float4 studio_composite(float4 position [[position]], texture2d<float> color [[texture(0)]],
                                     texture2d<uint> opaque [[texture(1)]], texture2d<uint> clear [[texture(2)]],
                                     constant InkFrame& frame [[buffer(0)]]) {
        int2 p = int2(position.xy);
        int2 size = int2(opaque.get_width(), opaque.get_height());
        uint opaqueID = opaque.read(uint2(p)).r;
        uint clearID = frame.hasTransparency ? clear.read(uint2(p)).r : 0;
        float4 stage = color.read(uint2(p));
        if (opaqueID == 0 && clearID == 0) {
            float2 edge = min(float2(p), float2(size - 1 - p));
            stage *= smoothstep(0.0, min(36.0, 0.12 * min(size.x, size.y)), min(edge.x, edge.y));
        }

        float alpha = 0;
        for (uint i = 0; i < 8; ++i) {
            int2 q = p + neighbors[i];
            if (any(q < 0) || any(q >= size)) continue;
            uint other = opaque.read(uint2(q)).r;
            uint otherClear = frame.hasTransparency ? clear.read(uint2(q)).r : 0;
            float edge = opaqueID != other ? ((opaqueID == 0 || other == 0) ? 0.44 : 0.23) : 0;
            if (clearID != otherClear) edge = max(edge, 0.18);
            alpha = max(alpha, edge * (i < 4 ? 1.0 : 0.40));
        }
        float3 ink = float3(0.10, 0.11, 0.13);
        return (float4(ink * alpha, alpha) + stage * (1 - alpha)) * frame.opacity;
    }
    """
}

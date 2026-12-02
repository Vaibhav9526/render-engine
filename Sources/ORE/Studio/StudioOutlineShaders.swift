extension StudioShaders {
    static let outline = """
    struct InkFrame {
        uint2 origin;
        float silhouette;
        float seam;
        uint count;
        uint hasTransparency;
    };

    struct InkOffset { int2 delta; float distance; float padding; };

    fragment uint studio_id(constant uint& id [[buffer(0)]]) { return id; }

    fragment float4 studio_composite(float4 position [[position]], texture2d<float> color [[texture(0)]],
                                     texture2d<uint> opaque [[texture(1)]], texture2d<uint> clear [[texture(2)]],
                                     constant InkFrame& frame [[buffer(0)]],
                                     const device InkOffset* neighbors [[buffer(1)]]) {
        int2 p = int2(uint2(position.xy) - frame.origin);
        int2 size = int2(opaque.get_width(), opaque.get_height());
        uint id = opaque.read(uint2(p)).r;
        uint clearID = frame.hasTransparency ? clear.read(uint2(p)).r : 0;
        float4 stage = color.read(uint2(p));
        // Ground shadow is cut by the stage viewport; fade everything that is not an object towards the edge
        // (48 px) so it dissolves instead of ending in a hard line.
        float2 toEdge = min(float2(p), float2(size - 1 - p));
        float edgeFade = id == 0 ? smoothstep(0.0, 48.0, min(toEdge.x, toEdge.y)) : 1.0;
        stage *= edgeFade;
        float silhouette = 0, seam = 0;

        for (uint i = 0; i < frame.count; ++i) {
            InkOffset tap = neighbors[i];
            if (tap.distance >= max(frame.silhouette, frame.seam) + 1) break;
            int2 q = p + tap.delta;
            // The edge of a cropped stage is a viewport boundary, not a part boundary.
            if (any(q < 0) || any(q >= size)) continue;
            uint other = opaque.read(uint2(q)).r;
            uint otherClear = frame.hasTransparency ? clear.read(uint2(q)).r : 0;
            if (id == other && clearID == otherClear) continue;
            float adjacentAlpha = color.read(uint2(q)).a;
            if ((id == 0) != (other == 0)) {
                float opacity = id == 0 ? adjacentAlpha : stage.a;
                silhouette = max(silhouette, saturate(frame.silhouette + 1 - tap.distance) * opacity);
            } else {
                seam = max(seam, saturate(frame.seam + 1 - tap.distance) * max(stage.a, adjacentAlpha));
            }
        }
        float alpha = max(silhouette, seam);
        float3 ink = float3(0.10, 0.10, 0.12);
        return float4(ink * alpha, alpha) + stage * (1 - alpha);
    }
    """
}

extension StudioShaders {
    static let room = """
    static float3 cubeDirection(uint3 pixel, uint extent) {
        float2 uv = (float2(pixel.xy) + 0.5) * (2.0 / float(extent)) - 1;
        switch (pixel.z) {
            case 0: return normalize(float3(1, -uv.y, -uv.x)); // +X
            case 1: return normalize(float3(-1, -uv.y, uv.x)); // -X
            case 2: return normalize(float3(uv.x, 1, uv.y));   // +Y
            case 3: return normalize(float3(uv.x, -1, -uv.y)); // -Y
            case 4: return normalize(float3(uv.x, -uv.y, 1));  // +Z
            default: return normalize(float3(-uv.x, -uv.y, -1));
        }
    }

    static float3x3 basisAround(float3 axis) {
        float3 helper = abs(axis.y) < 0.99 ? float3(0, 1, 0) : float3(0, 0, 1);
        float3 right = normalize(cross(helper, axis));
        return float3x3(right, cross(axis, right), axis);
    }

    static float softbox(float3 direction, float3 aim, float2 halfSize) {
        float3 local = transpose(basisAround(normalize(aim))) * direction;
        if (local.z <= 0) return 0;
        float2 edge = halfSize - abs(local.xy / local.z);
        return smoothstep(-0.03, 0.03, min(edge.x, edge.y));
    }

    static float3 roomRadiance(float3 direction) {
        float3 room = mix(float3(0.10, 0.12, 0.16), float3(0.29, 0.32, 0.37),
                          smoothstep(-0.2, 0.65, direction.y));
        room += float3(0.16, 0.12, 0.08) * smoothstep(0.0, 0.50, -direction.y);
        room += 0.09 * smoothstep(-0.4, 0.9, -direction.x);
        float3 lights = softbox(direction, float3(-0.55, 0.62, 0.56), float2(0.45, 0.32))
                      * float3(1, 0.97, 0.92) * 4.4;
        lights += softbox(direction, float3(0.85, 0.22, 0.3), float2(0.16, 0.62)) * 1.7;
        lights += softbox(direction, float3(0, 1, 0), float2(0.60, 0.45)) * 1.5;
        lights += softbox(direction, float3(0.35, 0.45, -0.85), float2(0.40, 0.14))
                * float3(0.80, 0.88, 1) * 1.9;
        return room + lights;
    }

    static float2 hammersley(uint i, uint count) {
        return float2(float(i) / float(count), float(reverse_bits(i)) * 2.3283064365386963e-10);
    }

    static float3 sphericalSample(float azimuth, float cosTheta) {
        float sinTheta = sqrt(max(0.0, 1 - cosTheta * cosTheta));
        return float3(cos(azimuth) * sinTheta, sin(azimuth) * sinTheta, cosTheta);
    }

    kernel void studio_bake_radiance(texture2d_array<half, access::write> output [[texture(0)]],
                                     constant float& roughness [[buffer(0)]], uint3 p [[thread_position_in_grid]]) {
        float3 n = cubeDirection(p, output.get_width());
        if (roughness == 0) {
            output.write(half4(half3(roomRadiance(n)), 1), p.xy, p.z);
            return;
        }
        const uint sampleCount = 192;
        float3x3 basis = basisAround(n);
        float alpha = roughness * roughness;
        float alpha2 = alpha * alpha;
        float3 sum = 0;
        float weights = 0;
        for (uint i = 0; i < sampleCount; ++i) {
            float2 xi = hammersley(i, sampleCount);
            float cosTheta = sqrt((1 - xi.y) / (1 + (alpha2 - 1) * xi.y));
            float3 h = basis * sphericalSample(6.2831853 * xi.x, cosTheta);
            float3 l = reflect(-n, h);
            float weight = saturate(dot(n, l));
            if (weight <= 0) continue;
            sum += roomRadiance(l) * weight;
            weights += weight;
        }
        output.write(half4(half3(sum / max(weights, 1e-4)), 1), p.xy, p.z);
    }

    kernel void studio_bake_irradiance(texture2d_array<half, access::write> output [[texture(0)]],
                                       uint3 p [[thread_position_in_grid]]) {
        const uint sampleCount = 512;
        float3x3 basis = basisAround(cubeDirection(p, output.get_width()));
        float3 sum = 0;
        for (uint i = 0; i < sampleCount; ++i) {
            float2 xi = hammersley(i, sampleCount);
            float3 direction = basis * sphericalSample(6.2831853 * xi.x, sqrt(1 - xi.y));
            sum += roomRadiance(direction);
        }
        // Cosine-weighted sampling absorbs cos(theta) / pi into the PDF.
        output.write(half4(half3(sum / sampleCount), 1), p.xy, p.z);
    }
    """
}

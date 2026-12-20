extension StudioShaders {
    static let ambientOcclusion = """
    struct AOFrame {
        float4 eyeRadius;
        float4 forwardStrength;
        float4 rayOrigin;
        float4 rayX;
        float4 rayY;
        float2 targetSize;
    };

    constant uint ordered4x4[16] = {0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5};

    static float3 pixelRay(int2 p, int2 size, constant AOFrame& frame) {
        float2 uv = (float2(p) + 0.5) / float2(size);
        return frame.rayOrigin.xyz + uv.x * frame.rayX.xyz + uv.y * frame.rayY.xyz;
    }

    static float distanceAt(texture2d<float> depth, int2 p, int2 size) {
        if (any(p < 0) || any(p >= size)) return 0;
        return depth.read(uint2(p)).r;
    }

    static float3 shorterTangent(texture2d<float> depth, int2 p, int2 axis, int2 size,
                                float3 center, float centerDepth, constant AOFrame& frame) {
        float front = distanceAt(depth, p + axis, size);
        float back = distanceAt(depth, p - axis, size);
        float3 a = pixelRay(p + axis, size, frame) * front - center;
        float3 b = center - pixelRay(p - axis, size, frame) * back;
        if (front <= 0 && back <= 0) {
            return (pixelRay(p + axis, size, frame) - pixelRay(p, size, frame)) * centerDepth;
        }
        return back <= 0 || (front > 0 && dot(a, a) < dot(b, b)) ? a : b;
    }

    fragment float studio_distance(Surface in [[stage_in]], constant AOFrame& frame [[buffer(3)]]) {
        if (in.section < 0) discard_fragment();
        return dot(in.world - frame.eyeRadius.xyz, frame.forwardStrength.xyz);
    }

    fragment float studio_ao(float4 position [[position]], texture2d<float> depth [[texture(0)]],
                             constant AOFrame& frame [[buffer(3)]]) {
        int2 p = int2(position.xy);
        int2 size = int2(depth.get_width(), depth.get_height());
        float z = depth.read(uint2(p)).r;
        if (z <= 0) return 1;
        float3 center = pixelRay(p, size, frame) * z;
        float3 dx = shorterTangent(depth, p, int2(1, 0), size, center, z, frame);
        float3 dy = shorterTangent(depth, p, int2(0, 1), size, center, z, frame);
        float3 crossProduct = cross(dx, dy);
        if (dot(crossProduct, crossProduct) <= 1e-20) return 1;
        float3 n = normalize(crossProduct);
        if (dot(n, center) > 0) n = -n;

        float radius = frame.eyeRadius.w;
        float radius2 = radius * radius;
        float pixelSize = z * length(frame.rayY.xyz) / float(size.y);
        float pixelRadius = clamp(radius / max(pixelSize, 1e-7), 2.0, 36.0);
        float turn = (float(ordered4x4[(p.y & 3) * 4 + (p.x & 3)]) + 0.5) / 16;
        float angle = 6.2831853 * turn;
        float2 arm = float2(cos(angle), sin(angle));
        const float2 spiral = float2(-0.737369, 0.675490);
        float sum = 0;
        for (int i = 0; i < 12; ++i) {
            float ring = max(1.0, (float(i) + 1.0) / 12 * pixelRadius);
            int2 q = p + int2(round(arm * ring));
            arm = float2(dot(arm, float2(spiral.x, -spiral.y)), dot(arm, spiral.yx));
            float sampleDepth = distanceAt(depth, q, size);
            if (sampleDepth <= 0) continue;
            float3 delta = pixelRay(q, size, frame) * sampleDepth - center;
            float dist2 = dot(delta, delta);
            float height = max(0.0, dot(n, delta) - max(0.007 * radius, 0.5 * pixelSize));
            float falloff = saturate(1 - dist2 / radius2);
            sum += height * falloff * falloff * radius / (dist2 + 0.045 * radius2);
        }
        return saturate(1 - frame.forwardStrength.w * sum / 12);
    }

    fragment float studio_ao_blur(float4 position [[position]], texture2d<float> depth [[texture(0)]],
                                  texture2d<float> raw [[texture(1)]], constant AOFrame& frame [[buffer(3)]]) {
        int2 p = int2(position.xy);
        int2 size = int2(depth.get_width(), depth.get_height());
        float z = depth.read(uint2(p)).r;
        if (z <= 0) return 1;
        float3 center = pixelRay(p, size, frame) * z;
        float cutoff = 0.20 * frame.eyeRadius.w;
        float sum = 0, weights = 0;
        for (int y = -1; y <= 1; ++y) {
            for (int x = -1; x <= 1; ++x) {
                int2 q = p + int2(x, y);
                float sampleDepth = distanceAt(depth, q, size);
                if (sampleDepth <= 0) continue;
                float3 other = pixelRay(q, size, frame) * sampleDepth;
                float weight = max(0.0, 1 - distance(center, other) / cutoff);
                sum += raw.read(uint2(q)).r * weight;
                weights += weight;
            }
        }
        return sum / weights; // The center tap always has weight 1.
    }

    static float resolveAO(float2 position, float3 world, texture2d<float> depth, texture2d<float> ao,
                           constant AOFrame& frame) {
        int2 size = int2(depth.get_width(), depth.get_height());
        float2 pixel = position / frame.targetSize * float2(size) - 0.5;
        int2 base = int2(floor(pixel));
        float2 frac = fract(pixel);
        float z = dot(world - frame.eyeRadius.xyz, frame.forwardStrength.xyz);
        float cutoff = 0.25 * frame.eyeRadius.w;
        float sum = 0, weights = 0;
        for (int i = 0; i < 4; ++i) {
            int2 offset = int2(i & 1, i >> 1);
            int2 q = clamp(base + offset, int2(0), size - 1);
            float sampleDepth = depth.read(uint2(q)).r;
            if (sampleDepth <= 0) continue;
            float delta = abs(z - sampleDepth);
            float value = ao.read(uint2(q)).r;
            float2 bilinear = select(1 - frac, frac, offset != 0);
            float weight = bilinear.x * bilinear.y * max(0.0, 1 - delta / cutoff);
            sum += value * weight;
            weights += weight;
        }
        return mix(1, sum / max(weights, 1e-4), smoothstep(0.02, 0.32, weights));
    }
    """
}

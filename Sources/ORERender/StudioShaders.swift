enum StudioShaders {
    static let source = [base, ambientOcclusion, room, lighting].joined(separator: "\n")

    private static let base = """
    #include <metal_stdlib>
    using namespace metal;

    struct Frame {
        float4x4 viewProjection;
        float4x4 lightProjection;
        float4 eye;
        float4 light;  // direction, radius
        float4 ground; // center xz, floor y, half size
        float4 shadow; // light depth range, unused, viewport width and height
        float4 environment; // cos and sin of camera yaw
    };

    struct Object {
        float4x4 model;
        float4x4 normal;
        float4 color;
        float4 surface;
        float4 effects;
    };

    struct Surface {
        float4 position [[position]];
        float3 world;
        float3 normal;
        float3 local;
    };

    struct MeshVertex { packed_float3 position, normal; };

    vertex Surface studio_mesh(uint id [[vertex_id]], const device MeshVertex* vertices [[buffer(0)]],
                               constant Frame& frame [[buffer(1)]], constant Object& object [[buffer(2)]]) {
        float4 world = object.model * float4(float3(vertices[id].position), 1);
        return {frame.viewProjection * world, world.xyz, (object.normal * float4(float3(vertices[id].normal), 0)).xyz,
                float3(vertices[id].position)};
    }

    vertex float4 studio_light_depth(uint id [[vertex_id]], const device MeshVertex* vertices [[buffer(0)]],
                                    constant Frame& frame [[buffer(1)]], constant Object& object [[buffer(2)]]) {
        return frame.lightProjection * object.model * float4(float3(vertices[id].position), 1);
    }

    vertex Surface studio_ground(uint id [[vertex_id]], constant Frame& frame [[buffer(1)]]) {
        float2 corner = float2(id & 1u, id >> 1u) * 2 - 1;
        float2 xz = frame.ground.xy + corner * frame.ground.w;
        float3 world = float3(xz.x, frame.ground.z, xz.y);
        return {frame.viewProjection * float4(world, 1), world, float3(0, 1, 0), float3(0)};
    }

    vertex float4 studio_quad(uint id [[vertex_id]]) {
        return float4(float(id & 1u) * 2 - 1, 1 - float(id >> 1u) * 2, 0, 1);
    }

    constant float2 shadowDisk[] = {
        {-0.326, -0.406}, {-0.840, -0.074}, {-0.696,  0.457}, {-0.203,  0.621},
        { 0.962, -0.195}, { 0.473, -0.480}, { 0.519,  0.767}, { 0.185, -0.893},
        { 0.507,  0.064}, { 0.896,  0.412}, {-0.322, -0.933}, {-0.792, -0.598}
    };

    static float3 lightCoordinates(float3 world, constant Frame& frame) {
        float3 ndc = (frame.lightProjection * float4(world, 1)).xyz; // orthographic
        return float3(ndc.xy * float2(0.5, -0.5) + 0.5, ndc.z);
    }

    static bool inLight(float3 p) {
        return all(p >= 0.0) && all(p <= 1.0);
    }

    static float shadowVisibility(float3 world, float3 n, constant Frame& frame, depth2d<float> map) {
        constexpr sampler pcf(coord::normalized, address::clamp_to_edge, filter::linear, compare_func::less_equal);
        float facing = dot(n, frame.light.xyz);
        float bias = 0.004 * frame.light.w * (1 + 4 * (1 - saturate(facing)));
        float3 p = lightCoordinates(world + n * bias, frame);
        if (!inLight(p)) return 1;
        float step = 2.5 / float(map.get_width());
        float visibility = 0;
        for (uint i = 0; i < 8; ++i)
            visibility += map.sample_compare(pcf, p.xy + shadowDisk[i] * step, p.z - 0.0015);
        float grazing = smoothstep(-0.35, 0.25, facing);
        return mix(grazing, visibility / 8, smoothstep(-0.2, 0.1, facing));
    }

    static float3 srgbEncode(float3 linear) {
        return select(1.055 * pow(max(linear, 0.0), float3(1.0 / 2.4)) - 0.055,
                      linear * 12.92, linear <= 0.0031308);
    }

    static float3 srgbDecode(float3 encoded) {
        return select(pow((encoded + 0.055) / 1.055, float3(2.4)), encoded / 12.92, encoded <= 0.04045);
    }

    fragment float studio_contact_mask(Surface in [[stage_in]], constant Frame& frame [[buffer(1)]],
                                        depth2d<float> map [[texture(0)]]) {
        constexpr sampler nearest(coord::normalized, address::clamp_to_edge, filter::nearest);
        constexpr sampler pcf(coord::normalized, address::clamp_to_edge, filter::linear, compare_func::less_equal);
        float radius = length(in.world.xz - frame.ground.xy) / frame.ground.w;
        float fade = 1 - smoothstep(0.48, 1, radius);
        float3 p = lightCoordinates(in.world, frame);
        if (!inLight(p) || fade <= 0) return 0;

        // Blocker distance estimates a softbox penumbra. Close contacts use a narrow filter and more opacity.
        float texel = 1.0 / float(map.get_width());
        float distanceSum = 0;
        float count = 0;
        for (uint i = 0; i < 8; ++i) {
            float z = map.sample(nearest, p.xy + shadowDisk[i] * (24 * texel));
            float distance = (p.z - z) * frame.shadow.x;
            if (distance > 0.001) {
                distanceSum += distance;
                count += 1;
            }
        }
        float separation = distanceSum / max(count, 1.0);
        float step = clamp(1.8 + 38 * separation, 1.8, 23.0) * texel;
        // Rotate the taps in a fixed screen-space pattern before the tent reconstruction.
        uint2 tile = uint2(in.position.xy) & 3u;
        float angle = 6.2831853 * float((tile.x * 7 + tile.y * 11) & 15u) / 16;
        float2 arm = float2(cos(angle), sin(angle));
        float blocked = 0;
        for (float2 offset : shadowDisk) {
            float2 rotated = float2(dot(offset, float2(arm.x, -arm.y)), dot(offset, arm.yx));
            blocked += 1 - map.sample_compare(pcf, p.xy + rotated * step, p.z - 0.00015);
        }
        float density = mix(0.70, 0.17, smoothstep(0.015, 0.78, separation));
        return fade * density * blocked / 12;
    }

    fragment float4 studio_contact(float4 position [[position]], constant Frame& frame [[buffer(1)]],
                                    texture2d<half> contact [[texture(0)]]) {
        constexpr sampler linear(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 uv = position.xy / frame.shadow.zw;
        float2 d = 0.75 / float2(contact.get_width(), contact.get_height());
        float alpha = 0.25 * (contact.sample(linear, uv - d).r + contact.sample(linear, uv + d).r
                            + contact.sample(linear, uv + d * float2(-1, 1)).r
                            + contact.sample(linear, uv + d * float2(1, -1)).r);
        float2 edge = min(position.xy, frame.shadow.zw - position.xy);
        float fade = smoothstep(0.0, min(24.0, 0.08 * min(frame.shadow.z, frame.shadow.w)), min(edge.x, edge.y));
        return float4(0, 0, 0, alpha * fade);
    }

    fragment float4 studio_composite(float4 position [[position]], texture2d<half> source [[texture(0)]],
                                     constant float4& backdrop [[buffer(0)]], constant float& opacity [[buffer(1)]]) {
        float4 stage = float4(source.read(uint2(position.xy))) * opacity;
        float remaining = (1 - stage.a) * backdrop.a;
        float alpha = stage.a + remaining;
        float3 linear = stage.rgb + srgbDecode(backdrop.rgb) * remaining;
        float3 display = srgbEncode(saturate(linear / max(alpha, 1e-6)));
        return float4(display * alpha, alpha);
    }

    """

}

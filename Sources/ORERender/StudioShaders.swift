enum StudioShaders {
    static let source = [base, ambientOcclusion, outline, room, lighting].joined(separator: "\n")

    private static let base = """
    #include <metal_stdlib>
    using namespace metal;

    struct Frame {
        float4x4 viewProjection;
        float4x4 lightProjection;
        float4 eye;
        float4 light;  // direction, radius
        float4 ground; // center xz, floor y, half size
        float4 shadow; // depth range, softness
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
        float step = frame.shadow.y / float(map.get_width());
        float visibility = 0;
        for (float2 offset : shadowDisk)
            visibility += map.sample_compare(pcf, p.xy + offset * step, p.z - 0.0015);
        float grazing = smoothstep(-0.35, 0.25, facing);
        return mix(grazing, visibility / 12, smoothstep(-0.2, 0.1, facing));
    }

    static float3 srgbEncode(float3 linear) {
        return select(1.055 * pow(max(linear, 0.0), float3(1.0 / 2.4)) - 0.055,
                      linear * 12.92, linear <= 0.0031308);
    }

    fragment float4 studio_contact(Surface in [[stage_in]], constant Frame& frame [[buffer(1)]],
                                   depth2d<float> map [[texture(0)]]) {
        constexpr sampler nearest(coord::normalized, address::clamp_to_edge, filter::nearest);
        float3 p = lightCoordinates(in.world, frame);
        if (!inLight(p)) return 0;
        float step = frame.shadow.y * 2.6 / float(map.get_width());
        float blocked = 0;
        for (float2 offset : shadowDisk) {
            float depth = map.sample(nearest, p.xy + offset * step);
            float height = (p.z - depth) * frame.shadow.x * frame.light.y;
            blocked += smoothstep(0.0002, 0.003, height) * (1 - smoothstep(0.08, 0.95, height / frame.light.w));
        }
        float r = length(in.world.xz - frame.ground.xy) / frame.ground.w;
        float alpha = 0.38 * (blocked / 12) * (1 - smoothstep(0.58, 1, r));
        return float4(0, 0, 0, alpha);
    }

    """

}

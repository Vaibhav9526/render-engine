extension StudioShaders {
    static let lighting = """
    static float3 srgbDecode(float3 encoded) {
        return select(pow((encoded + 0.055) / 1.055, float3(2.4)), encoded / 12.92, encoded <= 0.04045);
    }

    static float3 agx(float3 linear) {
        const float3x3 toRec2020 = float3x3(float3(0.6274, 0.0691, 0.0164),
                                           float3(0.3293, 0.9195, 0.0880),
                                           float3(0.0433, 0.0113, 0.8956));
        const float3x3 toSRGB = float3x3(float3(1.6605, -0.1246, -0.0182),
                                        float3(-0.5876, 1.1329, -0.1006),
                                        float3(-0.0728, -0.0083, 1.1187));
        const float3x3 inset = float3x3(float3(0.8566271533, 0.1373189729, 0.1118982130),
                                       float3(0.0951212405, 0.7612419906, 0.0767994186),
                                       float3(0.0482516061, 0.1014390365, 0.8113023684));
        const float3x3 outset = float3x3(float3(1.1271005818, -0.1413297635, -0.1413297635),
                                        float3(-0.1106066431, 1.1578237022, -0.1106066431),
                                        float3(-0.0164939387, -0.0164939387, 1.2519364066));
        float3 exposed = inset * (toRec2020 * (1.7 * linear));
        float3 ev = clamp(log2(max(exposed, 1e-10)), -12.47393, 4.026069);
        float3 x = (ev + 12.47393) / 16.5;
        float3 curve = (((((15.5 * x - 40.14) * x + 31.96) * x - 6.868) * x + 0.4298) * x + 0.1191) * x - 0.00232;
        float grey = dot(curve, float3(0.2126, 0.7152, 0.0722));
        float3 look = mix(float3(grey), pow(max(curve, 0.0), float3(1.3)), 1.365);
        float3 display = toSRGB * pow(max(outset * look, 0.0), float3(2.2));
        return srgbEncode(saturate(display));
    }

    static float3 orientProbe(float3 direction, float2 yaw) {
        return float3(yaw.x * direction.x - yaw.y * direction.z, direction.y,
                      yaw.y * direction.x + yaw.x * direction.z);
    }

    static float3 directLight(float3 base, float3 n, float3 v, float3 l, float roughness,
                              float3 color, float intensity) {
        float ndl = saturate(dot(n, l));
        if (ndl <= 0) return 0;
        float ndv = max(dot(n, v), 1e-4);
        float3 h = normalize(v + l);
        float ndh = saturate(dot(n, h));
        float vdh = saturate(dot(v, h));
        float alpha = roughness * roughness;
        float alpha2 = alpha * alpha;
        float d = ndh * ndh * (alpha2 - 1) + 1;
        float distribution = alpha2 / (3.14159265 * d * d);
        float smith = 0.5 / max(1e-6, ndl * sqrt(ndv * ndv * (1 - alpha2) + alpha2)
                                   + ndv * sqrt(ndl * ndl * (1 - alpha2) + alpha2));
        float fresnel = 0.04 + 0.96 * exp2((-5.55473 * vdh - 6.98316) * vdh);
        float3 diffuse = base * (1 - fresnel) / 3.14159265;
        return (diffuse + distribution * smith * fresnel) * (color * intensity * ndl);
    }

    static float2 splitSum(float ndv, float roughness) {
        float4 r = roughness * float4(-1, -0.0275, -0.572, 0.022) + float4(1, 0.0425, 1.04, -0.04);
        float a = min(r.x * r.x, exp2(-9.28 * ndv)) * r.x + r.y;
        return float2(-1.04, 1.04) * a + r.zw;
    }

    fragment float4 studio_surface(Surface in [[stage_in]], constant Frame& frame [[buffer(1)]],
                                   constant Object& object [[buffer(2)]], depth2d<float> map [[texture(0)]],
                                   texture2d<float> cameraDepth [[texture(1)]], texture2d<float> occlusion [[texture(2)]],
                                   texturecube<half> radiance [[texture(3)]], texturecube<half> irradiance [[texture(4)]],
                                   constant AOFrame& aoFrame [[buffer(3)]]) {
        constexpr sampler linear(filter::linear, mip_filter::linear);
        float3 v = normalize(frame.eye.xyz - in.world);
        float3 n = dot(in.normal, in.normal) > 1e-12 ? normalize(in.normal) : v;
        float ndv = saturate(dot(n, v));
        float3 base = srgbDecode(object.color.rgb);
        bool opaque = object.color.a >= 1;
        float visibility = opaque ? shadowVisibility(in.world, n, frame, map) : 1;
        float ao = opaque ? resolveAO(in.position.xy, in.world, cameraDepth, occlusion, aoFrame) : 1;
        float3 nx = dfdx(n), ny = dfdy(n);
        // The current scene material is a fixed dielectric. Filter its highlight where normals vary.
        float roughness = sqrt(0.42 * 0.42 + min(0.16, dot(nx, nx) + dot(ny, ny)));

        float3 key = directLight(base, n, v, frame.light.xyz, roughness, float3(1), 2.4)
                   * mix(0.55, 1.0, visibility) * mix(0.7, 1.0, ao);
        float3 rimDirection = normalize(float3(-0.65, 0.35, -0.65));
        float3 rim = directLight(base, n, v, rimDirection, roughness, float3(0.66, 0.80, 1.0), 0.55);

        float3 diffuse = float3(irradiance.sample(linear, orientProbe(n, frame.environment.xy), level(0)).rgb);
        float3 reflection = orientProbe(reflect(-v, n), frame.environment.xy);
        float mip = roughness * float(radiance.get_num_mip_levels() - 1);
        float3 prefiltered = float3(radiance.sample(linear, reflection, level(mip)).rgb);
        float2 fit = splitSum(ndv, roughness);
        float3 specular = prefiltered * max(0.0, 0.04 * fit.x + fit.y);
        float3 environment = 0.90 * mix(0.6, 1.0, visibility)
                           * (0.72 * base * diffuse * ao + specular * mix(0.25, 1.0, ao));
        return float4(agx(key + rim + environment) * object.color.a, object.color.a);
    }
    """
}

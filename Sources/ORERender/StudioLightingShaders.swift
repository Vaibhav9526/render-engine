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
        float3 look = mix(float3(grey), pow(max(curve, 0.0), float3(1.3)), 1.16);
        float3 display = toSRGB * pow(max(outset * look, 0.0), float3(2.2));
        return srgbEncode(saturate(display));
    }

    static float3 orientProbe(float3 direction, float2 yaw) {
        return float3(yaw.x * direction.x - yaw.y * direction.z, direction.y,
                      yaw.y * direction.x + yaw.x * direction.z);
    }

    static float fresnelWeight(float cosine) {
        return pow(1 - saturate(cosine), 5);
    }

    static float ggx(float ndl, float ndv, float ndh, float roughness) {
        float alpha = roughness * roughness;
        float alpha2 = alpha * alpha;
        float d = ndh * ndh * (alpha2 - 1) + 1;
        float distribution = alpha2 / (3.14159265 * d * d);
        float smith = 0.5 / max(1e-6, ndl * sqrt(ndv * ndv * (1 - alpha2) + alpha2)
                                   + ndv * sqrt(ndl * ndl * (1 - alpha2) + alpha2));
        return distribution * smith;
    }

    static float3 directLight(float3 diffuse, float3 f0, float3 n, float3 v, float3 l,
                              float roughness, float coat, float coatRoughness, float3 radiance) {
        float ndl = saturate(dot(n, l));
        if (ndl <= 0) return 0;
        float ndv = max(dot(n, v), 1e-4);
        float3 h = normalize(v + l);
        float ndh = saturate(dot(n, h));
        float weight = fresnelWeight(dot(v, h));
        float3 fresnel = mix(f0, float3(1), weight);
        float coatFresnel = coat * mix(0.04, 1.0, weight);
        float3 under = diffuse * (1 - fresnel) / 3.14159265 + fresnel * ggx(ndl, ndv, ndh, roughness);
        float clear = coatFresnel * ggx(ndl, ndv, ndh, coatRoughness);
        return (under * (1 - coatFresnel) + clear) * ndl * radiance;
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
        float glass = object.effects.y;
        float ndv = saturate(dot(n, v));
        if (glass < 0) {
            // An emissive halo fades to zero at its silhouette and never reflects the studio lights.
            if (ndv <= 0) discard_fragment();
            float opacity = object.color.a * smoothstep(0.0, 1.0, ndv);
            return float4(object.color.rgb * opacity, opacity);
        }
        if (glass > 0 && dot(n, v) < 0) discard_fragment();
        float3 base = srgbDecode(object.color.rgb);
        float grainAxis = in.local.x + 0.15 * sin(in.local.z * 7)
                        + 0.035 * sin(in.local.y * 21 + in.local.z * 13);
        float grain = 0.5 + 0.5 * sin(grainAxis * 52);
        base *= 1 - object.effects.w * 0.16 * grain * (1 - smoothstep(0.25, 0.65, fwidth(grainAxis * 52)));
        float3 f0 = mix(float3(0.04), base, object.surface.y);
        float3 diffuse = base * (1 - object.surface.y) * (1 - 0.90 * glass);
        bool opaque = object.color.a >= 1 && glass == 0;
        float visibility = opaque ? shadowVisibility(in.world, n, frame, map) : 1;
        float ao = opaque ? resolveAO(in.position.xy, in.world, cameraDepth, occlusion, aoFrame) : 1;
        float3 nx = dfdx(n), ny = dfdy(n);
        float variation = min(0.18, dot(nx, nx) + dot(ny, ny));
        float roughness = min(1.0, sqrt(object.surface.x * object.surface.x + variation));
        float coatRoughness = min(1.0, sqrt(object.surface.w * object.surface.w + variation));
        float coat = object.surface.z;

        float3 key = directLight(diffuse, f0, n, v, frame.light.xyz, roughness, coat, coatRoughness, float3(2.4))
                   * mix(0.55, 1.0, visibility) * mix(0.7, 1.0, ao);
        float3 rimDirection = normalize(float3(-0.65, 0.35, -0.65));
        float3 rim = directLight(diffuse, f0, n, v, rimDirection, roughness, coat, coatRoughness,
                                 float3(0.40, 0.47, 0.55));

        float3 ambient = float3(irradiance.sample(linear, orientProbe(n, frame.environment.xy), level(0)).rgb);
        float3 reflection = orientProbe(reflect(-v, n), frame.environment.xy);
        float levels = float(radiance.get_num_mip_levels() - 1);
        float3 prefiltered = float3(radiance.sample(linear, reflection, level(roughness * levels)).rgb);
        float2 fit = splitSum(ndv, roughness);
        float3 specular = prefiltered * max(0.0, f0 * fit.x + fit.y);
        float2 coatFit = splitSum(ndv, coatRoughness);
        float3 coatReflection = float3(radiance.sample(linear, reflection, level(coatRoughness * levels)).rgb);
        float coatWeight = coat * mix(0.04, 1.0, fresnelWeight(ndv));
        float3 environment = (0.72 * diffuse * ambient + specular) * (1 - coatWeight)
                           + coat * coatReflection * max(0.0, 0.04 * coatFit.x + coatFit.y);
        environment *= mix(0.25, 1.0, ao);
        float3 sheen = object.effects.x * pow(1 - ndv, 3) * ambient * 0.32;
        float emission = object.effects.z;
        float3 lit = agx(key + rim + environment + sheen + base * emission);
        lit = mix(lit, max(lit * 0.64, object.color.rgb), emission * 0.72);
        float opacity = mix(object.color.a, mix(object.color.a, 0.88, fresnelWeight(ndv)), glass);
        return float4(lit * opacity, opacity);
    }
    """
}

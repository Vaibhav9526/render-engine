extension StudioShaders {
    static let lighting = """
    // Tone-map the light on each surface before the display-linear transparency and coverage resolve.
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
        float3 exposed = inset * (toRec2020 * (1.55 * linear));
        float3 ev = clamp(log2(max(exposed, 1e-10)), -12.47393, 4.026069);
        float3 x = (ev + 12.47393) / 16.5;
        float3 curve = (((((15.5 * x - 40.14) * x + 31.96) * x - 6.868) * x + 0.4298) * x + 0.1191) * x - 0.00232;
        float grey = dot(curve, float3(0.2627, 0.6780, 0.0593));
        float3 look = mix(float3(grey), pow(max(curve, 0.0), float3(1.29)), 1.19);
        float3 display = toSRGB * pow(max(outset * look, 0.0), float3(2.2));
        return saturate(display);
    }

    static float3 orientProbe(float3 direction, float2 yaw) {
        return float3(yaw.x * direction.x - yaw.y * direction.z, direction.y,
                      yaw.y * direction.x + yaw.x * direction.z);
    }

    static float fresnelWeight(float cosine) {
        float x = 1 - saturate(cosine);
        float x2 = x * x;
        return x2 * x2 * x;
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
        float3 halfVector = v + l;
        float3 h = halfVector * rsqrt(max(dot(halfVector, halfVector), 1e-12));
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
        if (in.section < 0) discard_fragment();
        float3 view = frame.eye.xyz - in.world;
        float3 v = view * rsqrt(max(dot(view, view), 1e-12));
        float3 n = dot(in.normal, in.normal) > 1e-12 ? normalize(in.normal) : v;
        float glass = object.effects.y;
        float facing = dot(n, v);
        float3 base = srgbDecode(object.color.rgb);
        if (glass < 0) {
            // An emissive halo fades to zero at its silhouette and never reflects the studio lights.
            if (facing <= 0) discard_fragment();
            float opacity = object.color.a * smoothstep(0.0, 1.0, facing);
            return float4(base * opacity, opacity);
        }
        // Filter sharp highlights where a curved normal changes across a pixel.
        float3 nx = dfdx(n), ny = dfdy(n);
        float variation = min(0.20, 0.65 * (dot(nx, nx) + dot(ny, ny)));
        float roughness = min(1.0, sqrt(object.surface.x * object.surface.x + variation));
        float ndv = saturate(facing);
        float3 reflection = orientProbe(reflect(-v, n), frame.environment.xy);
        float levels = float(radiance.get_num_mip_levels() - 1);
        float3 prefiltered = float3(radiance.sample(linear, reflection, level(roughness * levels)).rgb);
        if (glass > 0) {
            // A single visible interface per surface. Alpha is intercepted light, split into reflection and body tint.
            if (facing < 0) discard_fragment();
            float edge = fresnelWeight(ndv);
            float reflected = min(0.86, mix(object.surface.w, 1.0, edge)) * saturate(6 * object.color.a);
            float density = 1 - pow(max(0.0, 1 - object.color.a), 0.42 + 0.5 * (1 - ndv));
            density *= 1 - reflected;
            float3 reflectedColor = agx(0.12 + prefiltered);
            float3 body = base * (0.65 + 0.35 * object.color.a);
            return float4(reflectedColor * reflected + body * density, reflected + density);
        }

        if (object.effects.w > 0) {
            float grainAxis = in.local.x + 0.15 * sin(in.local.z * 7)
                            + 0.035 * sin(in.local.y * 21 + in.local.z * 13);
            float grain = 0.5 + 0.5 * sin(grainAxis * 52);
            base *= 1 - 0.16 * grain * (1 - smoothstep(0.25, 0.65, fwidth(grainAxis * 52)));
        }
        float3 f0 = mix(float3(0.04), base, object.surface.y);
        float3 diffuse = base * (1 - object.surface.y);
        bool opaque = object.color.a >= 1;
        float visibility = opaque ? shadowVisibility(in.world, n, frame, map) : 1;
        float ao = opaque ? resolveAO(in.position.xy, in.world, cameraDepth, occlusion, aoFrame) : 1;
        // Only the exposed back of a section is hatched. A hollow wall still shows its lit inner surface.
        bool sectioned = dot(object.cut.xyz, object.cut.xyz) > 0.5;
        if (sectioned && facing < 0) {
            float3 plane = in.world + v * (in.section / max(0.001, -dot(v, object.cut.xyz)));
            float3 right = normalize(cross(object.cut.xyz, float3(0, 1, 0)));
            float stripe = dot(plane, right + cross(right, object.cut.xyz)) * 34;
            float aa = max(fwidth(stripe), 0.001);
            float hatch = smoothstep(0.08 - aa, 0.08 + aa, abs(fract(stripe) - 0.5));
            float3 face = mix(base, float3(1), 0.28) * mix(0.82, 1.0, ao);
            return float4(agx(face * mix(0.60, 1.0, hatch)), 1) * object.color.a;
        }
        // Less light reaches the back of an open cavity. Keep the rim and the separate contents bright.
        if (sectioned) ao *= 1 - 0.24 * smoothstep(0.0, 0.55, in.section);
        float coat = object.surface.z;
        float coatRoughness = min(1.0, sqrt(object.surface.w * object.surface.w + variation));

        float3 key = directLight(diffuse, f0, n, v, frame.light.xyz, roughness, coat, coatRoughness,
                                 float3(2.55, 2.46, 2.35))
                   * mix(0.55, 1.0, visibility) * mix(0.70, 1.0, ao);
        float3 rimDirection = orientProbe(float3(-0.676, 0.302, -0.672),
                                          float2(frame.environment.x, -frame.environment.y));
        float3 rim = directLight(diffuse, f0, n, v, rimDirection, roughness, coat, coatRoughness,
                                 float3(0.41, 0.50, 0.63)) * mix(0.64, 1.0, ao);

        float3 ambient = float3(irradiance.sample(linear, orientProbe(n, frame.environment.xy), level(0)).rgb);
        float2 fit = splitSum(ndv, roughness);
        float3 specular = prefiltered * max(0.0, f0 * fit.x + fit.y);
        float2 coatFit = splitSum(ndv, coatRoughness);
        float3 coatReflection = float3(radiance.sample(linear, reflection, level(coatRoughness * levels)).rgb);
        float coatWeight = coat * mix(0.04, 1.0, fresnelWeight(ndv));
        float3 bounce = max(-n.y, 0.0) * float3(0.16, 0.13, 0.10);
        float3 environment = (diffuse * (0.72 * mix(0.6, 1.0, visibility) * ambient + bounce) + specular) * (1 - coatWeight)
                           + coat * coatReflection * max(0.0, 0.04 * coatFit.x + coatFit.y);
        environment *= mix(0.12, 1.0, ao);
        float3 sheen = object.effects.x * pow(1 - ndv, 3) * ambient * 0.32;
        float emission = object.effects.z;
        float3 lit = agx(key + rim + environment + sheen + base * emission);
        // Trace grazing edges with a narrow highlight, scaled to the change in facing per pixel.
        float edgeWidth = clamp(2.5 * fwidth(facing), 0.04, 0.28);
        float contour = 1 - smoothstep(0.0, edgeWidth, abs(facing));
        if (opaque && emission == 0) lit = mix(lit, float3(0.93), 0.68 * contour);
        lit = mix(lit, max(lit * 0.64, base), emission * 0.72);
        float opacity = object.color.a;
        return float4(lit * opacity, opacity);
    }
    """
}

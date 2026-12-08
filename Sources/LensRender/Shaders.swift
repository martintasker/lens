/// Metal Shading Language source, compiled at runtime.
enum Shaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 scale;     // aspect-fit scale of the quad
        float rotate180;  // 1 = turn the image round by 180 degrees
        float invert;     // 1 = invert colours
        float4 region;    // part of the displayed image to show: minX, minY, maxX, maxY (0...1, y down)
        float binarize;   // 1 = page black/white, rest grey (needs maps)
        float threshold;  // binarize: flattened brightness below this is ink
        float hasMaps;    // 1 = the maps texture is valid
        float side;       // 0 = whole page region, 1 = only the left page, 2 = only the right page
        float2 gutterA;   // gutter line (reader's frame): top end
        float2 gutterB;   // and bottom end
    };

    struct VertexOut {
        float4 position [[position]];
        float2 uv;       // texture coordinate in the camera image
        float2 reader;   // position in the reader's frame (0...1, y down), for the maps
    };

    vertex VertexOut vertexMain(uint vid [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        float2 c = corners[vid];
        VertexOut out;
        out.position = float4(c * u.scale, 0, 1);
        // Position within the shown region, then within the displayed image.
        float2 t = float2((c.x + 1) * 0.5, (1 - c.y) * 0.5);
        float2 uv = u.region.xy + t * (u.region.zw - u.region.xy);
        out.uv = u.rotate180 > 0.5 ? 1.0 - uv : uv;
        out.reader = u.rotate180 > 0.5 ? uv : 1.0 - uv;
        return out;
    }

    fragment float4 fragmentMain(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                 texture2d<float> tex [[texture(0)]], texture2d<float> maps [[texture(1)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float3 c = tex.sample(s, in.uv).rgb;

        if (u.binarize > 0.5 && u.hasMaps > 0.5) {
            float4 m = maps.sample(s, in.reader);
            float page = m.r;
            if (u.side > 0.5) {
                // Keep only one page: signed distance from the gutter line (positive = left page).
                float2 ab = u.gutterB - u.gutterA;
                float d = (ab.x * (in.reader.y - u.gutterA.y) - ab.y * (in.reader.x - u.gutterA.x)) / length(ab);
                float left = smoothstep(-0.004, 0.004, d);
                page *= (u.side < 1.5) ? left : 1.0 - left;
            }
            float lum = dot(c, float3(0.299, 0.587, 0.114));
            // Divide out the local paper brightness, so shadows and uneven light drop away.
            float paper = max(m.g, 0.15);
            float v = clamp(lum / paper, 0.0, 1.0);
            float ink = smoothstep(u.threshold - 0.05, u.threshold + 0.05, v);   // 0 = ink, 1 = paper
            float level = mix(ink, v, m.b);                                       // photos keep their tones
            c = mix(float3(0.5), float3(level), page);
        }

        if (u.invert > 0.5) { c = 1.0 - c; }
        return float4(c, 1.0);
    }
    """
}

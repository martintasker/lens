/// Metal Shading Language source, compiled at runtime.
enum Shaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 scale;     // aspect-fit scale of the quad
        float rotate180;  // 1 = turn the image round by 180 degrees
        float invert;     // 1 = invert colours
        float4 region;    // part of the displayed frame shown: centre x, centre y, width, height (frame-height units)
        float binarize;   // 1 = page black/white, rest grey (needs maps)
        float threshold;  // binarize: flattened brightness below this is ink
        float hasMaps;    // 1 = the maps texture is valid
        float side;       // 0 = whole page region, 1 = only the left page, 2 = only the right page
        float2 gutterA;   // gutter line (reader's frame): top end
        float2 gutterB;   // and bottom end
        float2 rot;       // region turn: (cos, sin) of its angle, clockwise on screen
        float frameAspect;// frame width / height
        float pad;
        float2 hintOrigin;   // reading hint: page-anchored line marking where the previous view ended
        float2 hintAxis;     //   unit "page down" direction (display frame, height units)
        float hintBoundary;  //   distance of that line from the origin along the axis
        float hintBand;      //   width of the soft edge
        float hintStrength;  //   0 = off ... 1 = full
        float hintDimLess;   //   1 = wash out the small side of the boundary, 0 = the large side
    };

    struct VertexOut {
        float4 position [[position]];
        float2 uv;       // texture coordinate in the camera image
        float2 reader;   // position in the reader's frame (0...1, y down), for the maps
        float2 disp;     // position in the displayed frame (0...1); outside means off the picture
        float2 hu;       // the same position in frame-height units, for the reading hint
    };

    vertex VertexOut vertexMain(uint vid [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        float2 c = corners[vid];
        VertexOut out;
        out.position = float4(c * u.scale, 0, 1);
        // Position within the shown region (its own axes), then in the displayed frame.
        float2 t = float2((c.x + 1) * 0.5, (1 - c.y) * 0.5);
        float2 local = (t - 0.5) * u.region.zw;
        float2 p = u.region.xy + float2(u.rot.x * local.x - u.rot.y * local.y, u.rot.y * local.x + u.rot.x * local.y);
        float2 uv = float2(p.x / u.frameAspect, p.y);
        out.disp = uv;
        out.hu = p;
        out.uv = u.rotate180 > 0.5 ? 1.0 - uv : uv;
        out.reader = u.rotate180 > 0.5 ? uv : 1.0 - uv;
        return out;
    }

    fragment float4 fragmentMain(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                 texture2d<float> tex [[texture(0)]], texture2d<float> maps [[texture(1)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        // A turned view can reach past the camera frame: show background there.
        if (in.disp.x < 0.0 || in.disp.x > 1.0 || in.disp.y < 0.0 || in.disp.y > 1.0) {
            return float4(0.08, 0.08, 0.08, 1.0);
        }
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

        // Reading hint: wash out what was already on screen before the last scroll, towards the
        // paper colour (white, or black when inverted), with a soft edge at the old view's limit.
        if (u.hintStrength > 0.0) {
            float d = dot(in.hu - u.hintOrigin, u.hintAxis);
            float amount = u.hintDimLess > 0.5
                ? 1.0 - smoothstep(u.hintBoundary - u.hintBand, u.hintBoundary, d)
                : smoothstep(u.hintBoundary, u.hintBoundary + u.hintBand, d);
            float3 paper = float3(u.invert > 0.5 ? 0.0 : 1.0);
            c = mix(c, paper, 0.65 * amount * u.hintStrength);
        }
        return float4(c, 1.0);
    }
    """
}

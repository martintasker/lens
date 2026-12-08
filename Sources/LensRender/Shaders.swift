/// Metal Shading Language source, compiled at runtime.
enum Shaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 scale;     // aspect-fit scale of the quad
        float rotate180;  // 1 = turn the image round by 180 degrees
        float invert;     // 1 = invert colours
        float4 region;    // part of the page/frame shown: centre x, centre y, width, height (height units)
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
        float2 hintAxis;     //   unit "page down" direction (height units)
        float hintBoundary;  //   distance of that line from the origin along the axis
        float hintBand;      //   width of the soft edge
        float hintStrength;  //   0 = off ... 1 = full
        float hintDimLess;   //   1 = wash out the small side of the boundary, 0 = the large side
        float4 warp;      // dewarp: halves (1 or 2 pages), columns, rows, on (1) / off (0)
        float2 warpSize;  //   size of the flat page(s), height units
        float2 pad2;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 t;        // position within the shown region (0...1, y down)
    };

    vertex VertexOut vertexMain(uint vid [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        float2 c = corners[vid];
        VertexOut out;
        out.position = float4(c * u.scale, 0, 1);
        out.t = float2((c.x + 1) * 0.5, (1 - c.y) * 0.5);
        return out;
    }

    // Where the flat page point g (0...1 across, 0...1 down the whole shown page area) lies in the
    // camera frame, by bilinear lookup in the dewarp mesh (one block of columns per page).
    float2 warpLookup(texture2d<float> mesh, constant Uniforms &u, float2 g) {
        float halves = u.warp.x, nx = u.warp.y, ny = u.warp.z;
        float pageIdx = min(floor(g.x * halves), halves - 1.0);
        float lx = g.x * halves - pageIdx;
        float gx = clamp(lx * nx, 0.0, nx - 0.0001);
        float gy = clamp(g.y * ny, 0.0, ny - 0.0001);
        uint i = uint(gx), j = uint(gy);
        float fx = gx - float(i), fy = gy - float(j);
        uint col = uint(pageIdx) * uint(nx + 1.0) + i;
        float2 p00 = mesh.read(uint2(col, j)).xy,     p10 = mesh.read(uint2(col + 1, j)).xy;
        float2 p01 = mesh.read(uint2(col, j + 1)).xy, p11 = mesh.read(uint2(col + 1, j + 1)).xy;
        return mix(mix(p00, p10, fx), mix(p01, p11, fx), fy);
    }

    fragment float4 fragmentMain(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                 texture2d<float> tex [[texture(0)]], texture2d<float> maps [[texture(1)]],
                                 texture2d<float> mesh [[texture(2)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        const float4 background = float4(0.08, 0.08, 0.08, 1.0);

        // Position in the space the region lives in: the camera frame, or the flat page when dewarping.
        float2 loc = (in.t - 0.5) * u.region.zw;
        float2 fp = u.region.xy + float2(u.rot.x * loc.x - u.rot.y * loc.y, u.rot.y * loc.x + u.rot.x * loc.y);

        float2 disp, uv, reader;
        if (u.warp.w > 0.5) {
            // Flattened: look the page point up in the mesh, which gives its place in the reader's frame.
            float2 g = fp / u.warpSize;
            if (g.x < 0.0 || g.x > 1.0 || g.y < 0.0 || g.y > 1.0) { return background; }
            float2 p = warpLookup(mesh, u, g);
            disp = float2(p.x / u.frameAspect, p.y);
            reader = disp;
            uv = 1.0 - disp;
        } else {
            disp = float2(fp.x / u.frameAspect, fp.y);
            uv = u.rotate180 > 0.5 ? 1.0 - disp : disp;
            reader = u.rotate180 > 0.5 ? disp : 1.0 - disp;
        }
        // A turned or flattened view can reach past the camera frame: show background there.
        if (disp.x < 0.0 || disp.x > 1.0 || disp.y < 0.0 || disp.y > 1.0) { return background; }

        float3 c = tex.sample(s, uv).rgb;

        if (u.binarize > 0.5 && u.hasMaps > 0.5) {
            float4 m = maps.sample(s, reader);
            float page = m.r;
            if (u.side > 0.5) {
                // Keep only one page: signed distance from the gutter line (positive = left page).
                float2 ab = u.gutterB - u.gutterA;
                float d = (ab.x * (reader.y - u.gutterA.y) - ab.y * (reader.x - u.gutterA.x)) / length(ab);
                float left = smoothstep(-0.004, 0.004, d);
                page *= (u.side < 1.5) ? left : 1.0 - left;
            }
            float lum = dot(c, float3(0.299, 0.587, 0.114));
            // Divide out the loc paper brightness, so shadows and uneven light drop away.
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
            float d = dot(fp - u.hintOrigin, u.hintAxis);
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

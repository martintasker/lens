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
    };

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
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
        return out;
    }

    fragment float4 fragmentMain(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                 texture2d<float> tex [[texture(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float4 c = tex.sample(s, in.uv);
        if (u.invert > 0.5) { c.rgb = 1.0 - c.rgb; }
        return c;
    }
    """
}

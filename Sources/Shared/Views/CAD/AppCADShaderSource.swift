import Metal

@MainActor
enum AppCADShaderLibrary {
    private static var cachedLibraries: [ObjectIdentifier: MTLLibrary] = [:]

    static func makeLibrary(device: MTLDevice) throws -> MTLLibrary {
        let key = ObjectIdentifier(device)
        if let cached = cachedLibraries[key] {
            return cached
        }
        if let defaultLib = device.makeDefaultLibrary(), defaultLib.functionNames.contains("cadLineVertex") {
            cachedLibraries[key] = defaultLib
            return defaultLib
        }
        let compiled = try device.makeLibrary(source: appCADMetalShaderSource, options: nil)
        cachedLibraries[key] = compiled
        return compiled
    }
}

private let appCADMetalShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct CADFrameUniforms {
    float4x4 worldToClip;
    float2 viewportSizePx;
    float2 cameraCenter;
    float pixelsPerWorldUnit;
    uint isDarkBackground;
    float contentScale;
    float lineWidthPx;
    uint lineWeightEnabled;
    float pad1;
    float pad2;
    float pad3;
};

struct CADLineInstanceGPU {
    float p0x;
    float p0y;
    float p1x;
    float p1y;
    uchar4 colorDark;
    uchar4 colorLight;
    float lengthWorld;
    ushort layerIndex;
    ushort flags;
};

struct CADTriangleVertexGPU {
    float x;
    float y;
    uchar4 colorDark;
    uchar4 colorLight;
    ushort layerIndex;
    ushort flags;
};

struct CADTextQuadInstanceGPU {
    float anchorX;
    float anchorY;
    float dirX;
    float dirY;
    float widthWorld;
    float heightWorld;
    float u0;
    float v0;
    float u1;
    float v1;
    uchar4 colorDark;
    uchar4 colorLight;
    ushort layerIndex;
    ushort pageIndex;
};

static_assert(sizeof(CADLineInstanceGPU) == 32, "Line instance stride must match C ABI");
static_assert(sizeof(CADTriangleVertexGPU) == 20, "Triangle vertex stride must match C ABI");
static_assert(sizeof(CADTextQuadInstanceGPU) == 52, "Text quad stride must match Swift");

struct CADLineVarying {
    float4 position [[position]];
    float4 color;
    float edgeCoord;
    float halfWidthPx;
    float alongPx;
    float contentScale;
    uint pattern [[flat]];
};

struct CADTriangleVarying {
    float4 position [[position]];
    float4 color;
};

struct CADTextVarying {
    float4 position [[position]];
    float2 uv;
    float4 color;
};

inline bool isLayerVisible(constant uint *layerBits, uint layerBitCount, ushort layerIndex) {
    uint idx = uint(layerIndex);
    if (idx >= layerBitCount) {
        return true;
    }
    uint word = layerBits[idx >> 5];
    return (word & (1u << (idx & 31u))) != 0u;
}

inline float4 resolveColor(uchar4 dark, uchar4 light, uint isDark) {
    uchar4 chosen = isDark != 0u ? dark : light;
    return float4(chosen) / 255.0;
}

vertex CADLineVarying cadLineVertex(
    uint vertexID [[vertex_id]],
    uint instanceID [[instance_id]],
    constant CADLineInstanceGPU *lines [[buffer(0)]],
    constant CADFrameUniforms &uniforms [[buffer(1)]],
    constant uint *layerBits [[buffer(2)]],
    constant uint &layerBitCount [[buffer(3)]]
) {
    CADLineVarying out;
    CADLineInstanceGPU seg = lines[instanceID];

    if (!isLayerVisible(layerBits, layerBitCount, seg.layerIndex)) {
        out.position = float4(2.0, 2.0, 0.0, 1.0);
        out.color = float4(0.0);
        out.edgeCoord = 0.0;
        out.halfWidthPx = 1.0;
        out.alongPx = 0.0;
        out.contentScale = 1.0;
        out.pattern = 0u;
        return out;
    }

    float2 rel0 = float2(seg.p0x, seg.p0y) - uniforms.cameraCenter;
    float2 rel1 = float2(seg.p1x, seg.p1y) - uniforms.cameraCenter;
    float4 clip0 = uniforms.worldToClip * float4(rel0, 0.0, 1.0);
    float4 clip1 = uniforms.worldToClip * float4(rel1, 0.0, 1.0);

    float2 ndc0 = clip0.xy;
    float2 ndc1 = clip1.xy;
    float2 halfVp = max(uniforms.viewportSizePx * 0.5, float2(1.0));
    float2 px0 = ndc0 * halfVp;
    float2 px1 = ndc1 * halfVp;

    float2 delta = px1 - px0;
    float lenPx = length(delta);
    float2 dir = lenPx > 1e-4 ? (delta / lenPx) : float2(1.0, 0.0);
    float2 perp = float2(-dir.y, dir.x);

    float strokeWidth = uniforms.lineWidthPx;
    if (uniforms.lineWeightEnabled != 0u) {
        uint weightCode = (uint(seg.flags) >> 4u) & 63u;
        if (weightCode > 0u) {
            float weightMm = float(weightCode) * 0.05;
            strokeWidth = clamp(weightMm * 3.4 * uniforms.contentScale, 0.9 * uniforms.contentScale, 5.8 * uniforms.contentScale);
        }
    }
    float halfWidth = max(strokeWidth * 0.5, 0.75);
    float aaExpand = halfWidth + 0.85;

    // 4-vertex triangle strip: 0=(start, -), 1=(start, +), 2=(end, -), 3=(end, +)
    float along = (vertexID & 2u) != 0u ? 1.0 : 0.0;
    float side = (vertexID & 1u) != 0u ? 1.0 : -1.0;

    float2 basePx = mix(px0, px1, along);
    float2 cap = dir * ((along * 2.0 - 1.0) * 0.45);
    float2 finalPx = basePx + cap + perp * (side * aaExpand);

    out.position = float4(finalPx / halfVp, 0.0, 1.0);
    out.color = resolveColor(seg.colorDark, seg.colorLight, uniforms.isDarkBackground);
    out.edgeCoord = side * aaExpand;
    out.halfWidthPx = halfWidth;
    out.alongPx = along * lenPx;
    out.contentScale = max(uniforms.contentScale, 1.0);
    out.pattern = uint(seg.flags) & 15u;
    return out;
}

inline bool dashVisible(float alongPx, float scale, uint pattern) {
    if (pattern == 0u) {
        return true;
    }
    if (pattern == 1u) {
        float phase = fmod(alongPx, 14.0 * scale);
        return phase <= 9.0 * scale;
    }
    if (pattern == 2u) {
        float phase = fmod(alongPx, 24.0 * scale);
        return phase <= 14.0 * scale || (phase >= 17.5 * scale && phase <= 20.5 * scale);
    }
    if (pattern == 3u) {
        float phase = fmod(alongPx, 18.0 * scale);
        return phase <= 10.0 * scale || (phase >= 13.0 * scale && phase <= 15.0 * scale);
    }
    if (pattern == 4u) {
        float phase = fmod(alongPx, 6.0 * scale);
        return phase <= 2.4 * scale;
    }
    float phase = fmod(alongPx, 8.0 * scale);
    return phase <= 5.0 * scale;
}

fragment float4 cadLineFragment(CADLineVarying in [[stage_in]]) {
    if (!dashVisible(in.alongPx, in.contentScale, in.pattern)) {
        discard_fragment();
    }
    float dist = abs(in.edgeCoord);
    float alpha = 1.0 - smoothstep(max(in.halfWidthPx - 0.35, 0.0), in.halfWidthPx + 0.85, dist);
    if (alpha <= 0.005) {
        discard_fragment();
    }
    return float4(in.color.rgb, in.color.a * alpha);
}

vertex CADTriangleVarying cadTriangleVertex(
    uint vertexID [[vertex_id]],
    constant CADTriangleVertexGPU *vertices [[buffer(0)]],
    constant CADFrameUniforms &uniforms [[buffer(1)]],
    constant uint *layerBits [[buffer(2)]],
    constant uint &layerBitCount [[buffer(3)]]
) {
    CADTriangleVarying out;
    CADTriangleVertexGPU v = vertices[vertexID];
    if (!isLayerVisible(layerBits, layerBitCount, v.layerIndex)) {
        out.position = float4(2.0, 2.0, 0.0, 1.0);
        out.color = float4(0.0);
        return out;
    }
    float2 rel = float2(v.x, v.y) - uniforms.cameraCenter;
    out.position = uniforms.worldToClip * float4(rel, 0.0, 1.0);
    float4 c = resolveColor(v.colorDark, v.colorLight, uniforms.isDarkBackground);
    out.color = float4(c.rgb, c.a * 0.82);
    return out;
}

fragment float4 cadTriangleFragment(CADTriangleVarying in [[stage_in]]) {
    return in.color;
}

vertex CADTextVarying cadTextVertex(
    uint vertexID [[vertex_id]],
    uint instanceID [[instance_id]],
    constant CADTextQuadInstanceGPU *quads [[buffer(0)]],
    constant CADFrameUniforms &uniforms [[buffer(1)]],
    constant uint *layerBits [[buffer(2)]],
    constant uint &layerBitCount [[buffer(3)]],
    constant uint &targetPageIndex [[buffer(4)]]
) {
    CADTextVarying out;
    CADTextQuadInstanceGPU q = quads[instanceID];

    float pixelHeight = q.heightWorld * uniforms.pixelsPerWorldUnit;
    if (uint(q.pageIndex) != targetPageIndex
        || pixelHeight < 5.0
        || !isLayerVisible(layerBits, layerBitCount, q.layerIndex)) {
        out.position = float4(2.0, 2.0, 0.0, 1.0);
        out.uv = float2(0.0);
        out.color = float4(0.0);
        return out;
    }

    float uFrac = (vertexID & 2u) != 0u ? 1.0 : 0.0;
    float vFrac = (vertexID & 1u) != 0u ? 1.0 : 0.0;

    float2 right = float2(q.dirX, q.dirY) * q.widthWorld;
    float2 up = float2(-q.dirY, q.dirX) * q.heightWorld;
    float2 worldPos = float2(q.anchorX, q.anchorY) + right * uFrac + up * vFrac;

    float2 rel = worldPos - uniforms.cameraCenter;
    out.position = uniforms.worldToClip * float4(rel, 0.0, 1.0);
    // CoreText rasterizes with top-down v0..v1 in MTLTexture; vFrac=1 is top of world text
    out.uv = float2(mix(q.u0, q.u1, uFrac), mix(q.v1, q.v0, vFrac));
    float fade = clamp((pixelHeight - 5.0) / 5.0, 0.0, 1.0);
    float4 c = resolveColor(q.colorDark, q.colorLight, uniforms.isDarkBackground);
    out.color = float4(c.rgb, c.a * fade);
    return out;
}

fragment float4 cadTextFragment(
    CADTextVarying in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]]
) {
    constexpr sampler texSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float coverage = atlasTex.sample(texSampler, in.uv).r;
    if (coverage <= 0.02) {
        discard_fragment();
    }
    return float4(in.color.rgb, in.color.a * coverage);
}
"""

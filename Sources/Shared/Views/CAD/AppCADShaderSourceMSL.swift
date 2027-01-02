import Foundation

let appCADMetalShaderSource = """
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
    float dashOffsetWorld;
    float dashPeriodWorld;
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

static_assert(sizeof(CADLineInstanceGPU) == 40, "Line instance stride must match C ABI");
static_assert(sizeof(CADTriangleVertexGPU) == 20, "Triangle vertex stride must match C ABI");
static_assert(sizeof(CADTextQuadInstanceGPU) == 52, "Text quad stride must match Swift");

struct CADLineVarying {
    float4 position [[position]];
    float4 color;
    float edgeCoord;
    float halfWidthPx;
    float alongPx;
    float segLenPx [[flat]];
    float segLenWorld [[flat]];
    float dashOffsetWorld [[flat]];
    float dashPeriodWorld [[flat]];
    float pixelsPerWorldUnit [[flat]];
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

inline float layerVisibilityAlpha(constant uint *layerBits, uint layerBitCount, ushort layerIndex) {
    uint idx = uint(layerIndex);
    if (idx >= layerBitCount) {
        return 1.0;
    }
    uint bitPos = idx * 2u;
    uint word = layerBits[bitPos >> 5u];
    uint state = (word >> (bitPos & 31u)) & 3u;
    if (state == 0u) {
        return 0.0;
    }
    return state == 1u ? 0.22 : 1.0;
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

    float layerAlpha = layerVisibilityAlpha(layerBits, layerBitCount, seg.layerIndex);
    if (layerAlpha <= 0.0) {
        out.position = float4(2.0, 2.0, 0.0, 1.0);
        out.color = float4(0.0);
        out.edgeCoord = 0.0;
        out.halfWidthPx = 1.0;
        out.alongPx = 0.0;
        out.segLenPx = 0.0;
        out.segLenWorld = 0.0;
        out.dashOffsetWorld = 0.0;
        out.dashPeriodWorld = 0.0;
        out.pixelsPerWorldUnit = 1.0;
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

    float2 marginNdc = (aaExpand + 1.0) / halfVp;
    float2 minNdc = min(ndc0, ndc1);
    float2 maxNdc = max(ndc0, ndc1);
    if (maxNdc.x < -1.0 - marginNdc.x || minNdc.x > 1.0 + marginNdc.x
        || maxNdc.y < -1.0 - marginNdc.y || minNdc.y > 1.0 + marginNdc.y) {
        out.position = float4(2.0, 2.0, 0.0, 1.0);
        out.color = float4(0.0);
        out.edgeCoord = 0.0;
        out.halfWidthPx = 1.0;
        out.alongPx = 0.0;
        out.segLenPx = 0.0;
        out.segLenWorld = 0.0;
        out.dashOffsetWorld = 0.0;
        out.dashPeriodWorld = 0.0;
        out.pixelsPerWorldUnit = 1.0;
        out.contentScale = 1.0;
        out.pattern = 0u;
        return out;
    }

    float2 px0 = ndc0 * halfVp;
    float2 px1 = ndc1 * halfVp;

    float2 delta = px1 - px0;
    float lenPx = length(delta);
    float2 dir = lenPx > 1e-4 ? (delta / lenPx) : float2(1.0, 0.0);
    float2 perp = float2(-dir.y, dir.x);

    // 4-vertex triangle strip: 0=(start, -), 1=(start, +), 2=(end, -), 3=(end, +)
    float along = (vertexID & 2u) != 0u ? 1.0 : 0.0;
    float side = (vertexID & 1u) != 0u ? 1.0 : -1.0;

    float capPx = clamp(aaExpand, 0.45, 2.5 * max(uniforms.contentScale, 1.0));
    float2 basePx = mix(px0, px1, along);
    float2 cap = dir * ((along * 2.0 - 1.0) * capPx);
    float2 finalPx = basePx + cap + perp * (side * aaExpand);

    out.position = float4(finalPx / halfVp, 0.0, 1.0);
    float4 lineColor = resolveColor(seg.colorDark, seg.colorLight, uniforms.isDarkBackground);
    out.color = float4(lineColor.rgb, lineColor.a * layerAlpha);
    out.edgeCoord = side * aaExpand;
    out.halfWidthPx = halfWidth;
    out.alongPx = along * (lenPx + 2.0 * capPx) - capPx;
    out.segLenPx = lenPx;
    out.segLenWorld = max(seg.lengthWorld, 0.0);
    out.dashOffsetWorld = max(seg.dashOffsetWorld, 0.0);
    out.dashPeriodWorld = max(seg.dashPeriodWorld, 0.0);
    out.pixelsPerWorldUnit = max(uniforms.pixelsPerWorldUnit, 1e-6);
    out.contentScale = max(uniforms.contentScale, 1.0);
    out.pattern = uint(seg.flags) & 15u;
    return out;
}

inline bool dashVisibleNormalized(float t, uint pattern) {
    if (pattern == 0u) {
        return true;
    }
    if (pattern == 1u) {
        return t <= 0.64;
    }
    if (pattern == 2u) {
        return t <= 0.58 || (t >= 0.73 && t <= 0.85);
    }
    if (pattern == 3u) {
        return t <= 0.56 || (t >= 0.72 && t <= 0.84);
    }
    if (pattern == 4u) {
        return t <= 0.40;
    }
    return t <= 0.625;
}

inline bool dashVisible(CADLineVarying in, float clampedAlongPx) {
    if (in.pattern == 0u) {
        return true;
    }
    float frac = in.segLenPx > 1e-4 ? clamp(clampedAlongPx / in.segLenPx, 0.0, 1.0) : 0.0;
    float posWorld = in.dashOffsetWorld + frac * in.segLenWorld;
    float periodPx = in.dashPeriodWorld * in.pixelsPerWorldUnit;
    if (in.dashPeriodWorld > 1e-4 && periodPx >= 4.0 * in.contentScale) {
        float phase = fract(posWorld / in.dashPeriodWorld);
        return dashVisibleNormalized(phase, in.pattern);
    }
    float screenPeriod = 14.0 * in.contentScale;
    if (in.pattern == 2u) screenPeriod = 24.0 * in.contentScale;
    else if (in.pattern == 3u) screenPeriod = 18.0 * in.contentScale;
    else if (in.pattern == 4u) screenPeriod = 6.0 * in.contentScale;
    else if (in.pattern == 5u) screenPeriod = 8.0 * in.contentScale;
    float phase = fract((posWorld * in.pixelsPerWorldUnit) / max(screenPeriod, 1.0));
    return dashVisibleNormalized(phase, in.pattern);
}

fragment float4 cadLineFragment(CADLineVarying in [[stage_in]]) {
    float clampedAlong = clamp(in.alongPx, 0.0, max(in.segLenPx, 0.0));
    if (!dashVisible(in, clampedAlong)) {
        discard_fragment();
    }
    float endDist = max(-in.alongPx, max(0.0, in.alongPx - in.segLenPx));
    float dist = length(float2(in.edgeCoord, endDist));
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
    constant uint &layerBitCount [[buffer(3)]],
    constant uint &triPassMode [[buffer(4)]]
) {
    CADTriangleVarying out;
    CADTriangleVertexGPU v = vertices[vertexID];
    bool isWipeout = (uint(v.flags) & 1u) != 0u;
    float layerAlpha = layerVisibilityAlpha(layerBits, layerBitCount, v.layerIndex);
    if (layerAlpha <= 0.0 || isWipeout != (triPassMode == 1u)) {
        out.position = float4(2.0, 2.0, 0.0, 1.0);
        out.color = float4(0.0);
        return out;
    }
    float2 rel = float2(v.x, v.y) - uniforms.cameraCenter;
    out.position = uniforms.worldToClip * float4(rel, 0.0, 1.0);
    if (isWipeout) {
        float3 bg = uniforms.isDarkBackground != 0u
            ? float3(0.067, 0.086, 0.114)
            : float3(0.969, 0.976, 0.988);
        out.color = float4(bg, layerAlpha);
    } else {
        float4 c = resolveColor(v.colorDark, v.colorLight, uniforms.isDarkBackground);
        out.color = float4(c.rgb, c.a * 0.82 * layerAlpha);
    }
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
    float layerAlpha = layerVisibilityAlpha(layerBits, layerBitCount, q.layerIndex);
    if (uint(q.pageIndex) != targetPageIndex
        || pixelHeight < 5.0
        || layerAlpha <= 0.0) {
        out.position = float4(2.0, 2.0, 0.0, 1.0);
        out.uv = float2(0.0);
        out.color = float4(0.0);
        return out;
    }

    float2 relAnchor = float2(q.anchorX, q.anchorY) - uniforms.cameraCenter;
    float2 rightW = float2(q.dirX, q.dirY) * q.widthWorld;
    float2 upW = float2(-q.dirY, q.dirX) * q.heightWorld;
    float2 clipAnchor = (uniforms.worldToClip * float4(relAnchor, 0.0, 1.0)).xy;
    float2 clipRight = (uniforms.worldToClip * float4(rightW, 0.0, 0.0)).xy;
    float2 clipUp = (uniforms.worldToClip * float4(upW, 0.0, 0.0)).xy;
    float2 clipCenter = clipAnchor + 0.5 * (clipRight + clipUp);
    float2 clipHalf = 0.5 * (abs(clipRight) + abs(clipUp));
    if (clipCenter.x + clipHalf.x < -1.0 || clipCenter.x - clipHalf.x > 1.0
        || clipCenter.y + clipHalf.y < -1.0 || clipCenter.y - clipHalf.y > 1.0) {
        out.position = float4(2.0, 2.0, 0.0, 1.0);
        out.uv = float2(0.0);
        out.color = float4(0.0);
        return out;
    }

    float uFrac = (vertexID & 2u) != 0u ? 1.0 : 0.0;
    float vFrac = (vertexID & 1u) != 0u ? 1.0 : 0.0;

    out.position = float4(clipAnchor + clipRight * uFrac + clipUp * vFrac, 0.0, 1.0);
    // CoreText rasterizes with top-down v0..v1 in MTLTexture; vFrac=1 is top of world text
    out.uv = float2(mix(q.u0, q.u1, uFrac), mix(q.v1, q.v0, vFrac));
    float fade = clamp((pixelHeight - 5.0) / 5.0, 0.0, 1.0);
    float4 c = resolveColor(q.colorDark, q.colorLight, uniforms.isDarkBackground);
    out.color = float4(c.rgb, c.a * fade * layerAlpha);
    return out;
}

fragment float4 cadTextFragment(
    CADTextVarying in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]]
) {
    constexpr sampler texSampler(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    float sd = atlasTex.sample(texSampler, in.uv).r;
    // Screen-space derivative AA over signed distance field (0.502 = 128/255 contour edge).
    // Slight threshold relaxation under heavy minification prevents thin CJK stems from dropping out.
    float fw = max(fwidth(sd), 0.002);
    float edgeCenter = mix(0.502, 0.44, smoothstep(0.12, 0.30, fw));
    float edgeWidth = clamp(fw * 0.72, 0.004, 0.28);
    float alpha = smoothstep(edgeCenter - edgeWidth, edgeCenter + edgeWidth, sd);
    if (alpha <= 0.015) {
        discard_fragment();
    }
    return float4(in.color.rgb, in.color.a * alpha);
}
"""

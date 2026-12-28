#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Beherith (mysterme@gmail.com)
// This shader is part of the Beyond All Reason repository.

//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__

in DataVS {
    flat vec4 g_color;
    vec2 g_uv;
    flat float g_value;
    flat float g_rawvalue;
    flat float g_uvoffset;
    flat float g_glyphAlpha;
    flat uint g_bartype;
    flat float g_limit;
};

uniform sampler2D healthbartexture;
uniform float skipGlyphsNumbers;

out vec4 fragColor;

#define BITUSEOVERLAY 1u
#define BITSHOWGLYPH 2u
#define BITPERCENTAGE 4u
#define BITTIMELEFT 8u
#define BITINTEGERNUMBER 16u
#define BITFLASHBAR 64u
#define BITCOLORCORRECT 128u
#define BITAMMO 256u
#define MAXAMMO 8.0

vec4 sampleAtlasGlyph(float col, float row, vec2 uv01)
{
    vec2 atlasUV = vec2(
        (col + uv01.x) * ATLASSTEP,
        1.0 - ((row + uv01.y) * ATLASSTEP)
    );
    return texture(healthbartexture, atlasUV);
}

vec4 over(vec4 under, vec4 top)
{
    float a = top.a + under.a * (1.0 - top.a);
    vec3 rgb = top.rgb * top.a + under.rgb * under.a * (1.0 - top.a);
    if (a > 0.0001) {
        rgb /= a;
    }
    return vec4(rgb, a);
}

void drawGlyph(inout vec4 color, vec2 pos, float col, float row)
{
    if (any(lessThan(pos, vec2(0.0))) || any(greaterThanEqual(pos, vec2(1.0)))) return;
    // Same atlas inset as HALFPIXEL in HealthbarsGL4.geom.glsl.
    const float inset = 0.0019765625 / ATLASSTEP;
    color = over(color, sampleAtlasGlyph(col, row, mix(vec2(inset), vec2(1.0 - inset), pos)));
}

vec4 drawLabel()
{
    vec4 color = vec4(0.0);
    vec2 pos = g_uv / BARHEIGHT + vec2(1.0, 0.0);
    if (skipGlyphsNumbers < 0.5) {
        if ((g_bartype & BITSHOWGLYPH) != 0u) drawGlyph(color, pos, 1.0, g_uvoffset / ATLASSTEP);
        pos.x += 1.0;
    }

    int n = int(g_rawvalue);
    if ((g_bartype & (BITPERCENTAGE | BITTIMELEFT)) != 0u) {
        bool timer = (g_bartype & BITTIMELEFT) != 0u;
        drawGlyph(color, pos, 0.0, timer ? 14.0 : 11.0);
        pos.x += 0.8;
        // Match the geometry shader's 40-second EMP decay scale.
        n = timer ? int(max(0.0, (g_rawvalue - 1.0) * 40.0)) : min(99, int(g_value * 100.0 + 0.5));
    } else if ((g_bartype & BITINTEGERNUMBER) == 0u) {
        return color;
    }

    drawGlyph(color, pos, 0.0, float(n % 10));
    pos.x += (g_bartype & BITINTEGERNUMBER) != 0u ? 0.6 : 0.7;
    if (n >= 10) drawGlyph(color, pos, 0.0, float((n / 10) % 10));
    pos.x += 0.7;
    if (n >= 100) drawGlyph(color, pos, 0.0, float((n / 100) % 10));
    return color;
}

void main(void)
{
    float aa = min(fwidth(g_uv.y), 0.5 * BARHEIGHT);
    if (g_uv.x < 0.0) {
        fragColor = drawLabel();
        fragColor.a *= g_glyphAlpha;
        if (fragColor.a < 0.05) discard;
        return;
    }

    vec2 size = vec2(2.0 * BARWIDTH, BARHEIGHT);
    vec2 edge = min(g_uv, size - g_uv);
    float outer = smoothstep(0.0, aa, min(min(edge.x, edge.y), edge.x + edge.y - BARCORNER));
    float inset = min(edge.x, edge.y) - BARCORNER;
    float inner = smoothstep(-0.5 * aa, 0.5 * aa, min(inset, edge.x + edge.y - 2.0 * BARCORNER - SMALLERCORNER));
    vec2 innerUV = clamp((g_uv - BARCORNER) / (size - 2.0 * BARCORNER), 0.0, 1.0);

    float fill = step(innerUV.x, g_value);
    float limit = floor(g_limit + 0.5);
    if ((g_bartype & BITAMMO) != 0u && limit >= 1.0 && limit <= MAXAMMO) {
        // One brick per ammunition round, cut by the same gap rule as the geometry shader.
        float slot = innerUV.x * limit;
        float index = floor(slot);
        float t = slot - index;
        float gapFrac = min(0.3, 0.12 * limit / (2.0 * BARWIDTH));
        float cut = step(t, 0.5 * gapFrac) * step(1.0, index) + step(1.0 - 0.5 * gapFrac, t) * step(index, limit - 2.0);
        fill = step(index + 0.5, floor(g_value * limit + 0.5)) * (1.0 - min(cut, 1.0));
    }

    // Same layers as the geometry shader: the background, which flashes on stun bars, then the bar color
    // at 20% over the inner area, darker towards the top, then the fill.
    vec4 background = mix(BGBOTTOMCOLOR, BGTOPCOLOR, g_uv.y / BARHEIGHT);
    if ((g_bartype & BITFLASHBAR) != 0u && mod(timeInfo.x, 10.0) > 4.0) background = min(background + 0.5, 1.0);
    vec3 color = g_color.rgb;
    background = over(background, vec4(color * mix(1.0, BOTTOMDARKENFACTOR, innerUV.y), 0.2 * inner));
    if ((g_bartype & BITCOLORCORRECT) != 0u) {
        float m = max(color.r, color.g);
        if (m > 0.0001) color /= m;
    }
    vec4 foreground = vec4(color * mix(BOTTOMDARKENFACTOR, 1.0, innerUV.y), 1.0);
    if ((g_bartype & BITUSEOVERLAY) != 0u) {
        foreground = sampleAtlasGlyph(3.0, g_uvoffset / ATLASSTEP, vec2(innerUV.x * 9.0, innerUV.y));
    }
    foreground.a *= fill * inner;
    fragColor = over(background, foreground);
    fragColor.a *= outer * g_color.a;
    if (fragColor.a < 0.05) discard;
}

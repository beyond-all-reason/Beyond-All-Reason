#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shader_storage_buffer_object : require
#extension GL_ARB_shading_language_420pack: require

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Beherith (mysterme@gmail.com)
// This shader is part of the Beyond All Reason repository.

#line 5000

layout (location = 0) in vec2 quadPos; // x,y in [0,1]
layout (location = 2) in vec4 height_timers;
layout (location = 3) in uvec4 bartype_index_ssboloc;
layout (location = 4) in vec4 mincolor;
layout (location = 5) in vec4 maxcolor;
layout (location = 7) in uvec4 instData;

layout (location = 6) in vec4 factoryAnchor; // xyz origin, w scale (zero for standalone units)

//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__

struct SUniformsBuffer {
    uint composite; //     u8 drawFlag; u8 unused1; u16 id;

    uint unused2;
    uint unused3;
    uint unused4;

    float maxHealth;
    float health;
    float unused5;
    float unused6;

    vec4 drawPos;
    vec4 speed;
    vec4[4] userDefined; // can't use float[16] because float in arrays occupies 4 * float space
};

layout(std140, binding=1) readonly buffer UniformsBuffer {
    SUniformsBuffer uni[];
};

#line 10000

uniform float cameraDistanceMultGlyph;
uniform float cameraDistanceMult;
uniform float skipGlyphsNumbers;

out DataVS {
    flat vec4 g_color;
    vec2 g_uv;
    flat float g_value;
    flat float g_rawvalue;
    flat float g_uvoffset;
    flat float g_glyphAlpha;
    flat uint g_bartype;
    flat float g_limit;
};

#define UNITUNIFORMS uni[instData.y]
#define UNIFORMLOC bartype_index_ssboloc.z
#define BARTYPE bartype_index_ssboloc.x

#define BITPERCENTAGE 4u
#define BITTIMELEFT 8u
#define BITINTEGERNUMBER 16u
#define BITGETPROGRESS 32u
#define BITCOLORCORRECT 128u
#define BITAMMO 256u

bool vertexClipped(vec4 clipspace, float tolerance) {
  return any(lessThan(clipspace.xyz, -clipspace.www * tolerance)) ||
         any(greaterThan(clipspace.xyz, clipspace.www * tolerance));
}

void main()
{
    // All four vertices of a rejected instance collapse outside the clip volume.
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
    vec4 centerpos = vec4(UNITUNIFORMS.drawPos.xyz, 1.0);
    float distanceToCamera = length(cameraViewInv[3].xyz - centerpos.xyz) * cameraDistanceMult;
    centerpos.y += HEIGHTOFFSET + height_timers.x;
    if (vertexClipped(cameraViewProj * centerpos, CLIPTOLERANCE)) return;

    float barAlpha = 1.0 - clamp((distanceToCamera - BARFADESTART) / float(BARFADEEND - BARFADESTART), 0.0, 1.0);
    float glyphAlpha = 1.0 - clamp((distanceToCamera * cameraDistanceMultGlyph - BARFADESTART) / float(BARFADEEND - BARFADESTART), 0.0, 1.0);
    bool ammo = (BARTYPE & BITAMMO) != 0u;
    bool stockpile = (BARTYPE & BITINTEGERNUMBER) != 0u;
    if (ammo) barAlpha = glyphAlpha;
    if (stockpile) glyphAlpha = barAlpha;
    if (barAlpha < MINALPHA) return;

    float relativeHealth = UNITUNIFORMS.health / max(UNITUNIFORMS.maxHealth, 0.001);
    float rawvalue = relativeHealth;
    bool matchesBuild = false;
    float scale = height_timers.y;
    uint row = bartype_index_ssboloc.y;
    if (UNIFORMLOC < 16u) {
        rawvalue = UNITUNIFORMS.userDefined[UNIFORMLOC / 4u][UNIFORMLOC % 4u];
    }
    if ((BARTYPE & BITGETPROGRESS) != 0u) {
        vec2 reload = UNITUNIFORMS.userDefined[0].zw;
        rawvalue = (timeInfo.x + timeInfo.w - reload.x) / max(reload.y - reload.x, 0.001);
    }

    #ifndef DEBUGSHOW
        if (!ammo && rawvalue < 0.00001) return;
        if ((BARTYPE & (BITPERCENTAGE | BITAMMO | BITGETPROGRESS)) != 0u && rawvalue > 0.999) return;
        // Only unit health tracks construction. Feature health uses slot 33.
        float buildProgress = UNITUNIFORMS.userDefined[0].x;
        if (buildProgress > 0.0 && buildProgress < 1.0 && abs(buildProgress - relativeHealth) < 0.03) {
            if (UNIFORMLOC == 32u) return;
            matchesBuild = true;
        }
    #endif

    if (factoryAnchor.w > 0.0) {
        uint factoryRow = bartype_index_ssboloc.y + bartype_index_ssboloc.w;
        #ifndef DEBUGSHOW
            if (matchesBuild && bartype_index_ssboloc.y > 0u) factoryRow -= 1u;
        #endif
        vec3 anchor = factoryAnchor.xyz + vec3(0.0, HEIGHTOFFSET, 0.0);
        // Keep the original position if moving to the factory would clip this row.
        vec4 clip = cameraViewProj * vec4(anchor, 1.0);
        vec2 size = vec2(cameraProj[0][0], cameraProj[1][1]) * BARSCALE * factoryAnchor.w;
        clip.y -= size.y * BARROWSTEP * BARHEIGHT * float(factoryRow);
        vec2 extent = size * vec2(BARWIDTH + 3.6 * BARHEIGHT, BARHEIGHT);
        if (all(lessThan(abs(clip.xy) + extent, vec2(clip.w)))) {
            centerpos.xyz = anchor;
            scale = factoryAnchor.w;
            row = factoryRow;
        }
    }
    float value = stockpile ? fract(rawvalue) : clamp(rawvalue, 0.0, 1.0);
    vec4 fillColor = mix(mincolor, maxcolor, value);
    if ((BARTYPE & BITCOLORCORRECT) > 0u) {
        float m = max(fillColor.r, fillColor.g);
        if (m > 0.0001) {
            fillColor.rgb = fillColor.rgb / m;
        }
    }

    float zoffset = BARROWSTEP * BARHEIGHT * float(row);

    // The geometry shader reserves one icon slot even for health labels.
    bool labels = glyphAlpha >= MINALPHA && skipGlyphsNumbers < 1.5;
    bool iconSlot = labels && skipGlyphsNumbers < 0.5;
    bool number = labels && (BARTYPE & (BITPERCENTAGE | BITTIMELEFT | BITINTEGERNUMBER)) != 0u;
    float glyphPad = BARHEIGHT * ((iconSlot ? 1.0 : 0.0) + (number ? 2.6 : 0.0));
    float primitiveX = mix(-BARWIDTH - glyphPad, BARWIDTH, quadPos.x);
    vec3 primitiveCoords = vec3(primitiveX, 0.0, quadPos.y * BARHEIGHT - zoffset) * BARSCALE * scale;

    mat3 rotY = mat3(cameraViewInv[0].xyz, cameraViewInv[2].xyz, cameraViewInv[1].xyz);
    vec4 worldPos = vec4(centerpos.xyz + rotY * primitiveCoords, 1.0);

    gl_Position = cameraViewProj * worldPos;

    g_uv = vec2(primitiveX + BARWIDTH, quadPos.y * BARHEIGHT);
    g_value = value;
    g_rawvalue = rawvalue;
    g_color = vec4(fillColor.rgb, barAlpha);
    g_uvoffset = height_timers.w;
    g_glyphAlpha = glyphAlpha;
    g_bartype = BARTYPE;
    g_limit = height_timers.z;
}

#version 330
#extension GL_ARB_separate_shader_objects : require

#define MAX_LIGHTS 64

uniform sampler2D DiffuseSampler;
uniform sampler2D DepthSampler;

layout(std140) uniform ColoredLightData {
    mat4 InverseProjection;
    mat4 InverseViewRotation;
    mat4 ProjectionMatrix;
    mat4 ViewRotation;
    vec4 OutputData;
    vec4 EffectData;
    vec4 Reserved;
    vec4 LightPosRadius[MAX_LIGHTS];
    vec4 LightColorIntensity[MAX_LIGHTS];
    // x: how much of the shader pack's orange block light to take back out (0 in daylight or without shaders).
    vec4 LightExtra[MAX_LIGHTS];
};

layout(location = 0) in vec2 texCoord;
layout(location = 0) out vec4 fragColor;

vec3 reconstructPosition(vec2 uv, float depth) {
    float clipDepth = Reserved.x > 0.5 ? depth : depth * 2.0 - 1.0;
    vec4 clip = vec4(uv * 2.0 - 1.0, clipDepth, 1.0);
    vec4 view = InverseProjection * clip;
    float safeW = abs(view.w) < 1.0e-6 ? (view.w < 0.0 ? -1.0e-6 : 1.0e-6) : view.w;
    return (InverseViewRotation * vec4(view.xyz / safeW, 0.0)).xyz;
}

vec3 srgbToLinear(vec3 color) {
    return pow(max(color, vec3(0.0)), vec3(2.2));
}

vec3 linearToSrgb(vec3 color) {
    return pow(max(color, vec3(0.0)), vec3(1.0 / 2.2));
}

void main() {
    vec3 sceneColor = texture(DiffuseSampler, texCoord).rgb;
    float depth = texture(DepthSampler, texCoord).r;
    int lightCount = int(OutputData.z + 0.5);
    if (lightCount <= 0 || EffectData.x <= 0.0 || depth <= 0.000001) {
        fragColor = vec4(max(sceneColor, vec3(0.0)), 1.0);
        return;
    }

    vec3 surface = reconstructPosition(texCoord, depth);
    if (length(surface) >= max(EffectData.y * 1.35, 256.0)) {
        fragColor = vec4(max(sceneColor, vec3(0.0)), 1.0);
        return;
    }

    const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
    // White lights share only this much of the mix, so a few of them don't wash out a colored one.
    const float NEUTRAL_SHARE = 0.1;
    vec3 accumulatedTint = vec3(0.0);
    float coloredWeight = 0.0;
    float neutralWeight = 0.0;
    float unwarmWeight = 0.0;
    for (int index = 0; index < MAX_LIGHTS; index++) {
        if (index >= lightCount) break;
        vec4 positionRadius = LightPosRadius[index];
        vec4 colorIntensity = LightColorIntensity[index];
        if (colorIntensity.a <= 0.0001) continue;

        float cameraDistance = length(positionRadius.xyz);
        float cameraFade = 1.0 - smoothstep(max(EffectData.y * 0.78, 1.0), max(EffectData.y, 2.0), cameraDistance);
        if (cameraFade <= 0.0001) continue;

        float distanceToLight = length(positionRadius.xyz - surface);
        float radius = max(positionRadius.w * EffectData.w, 0.25);
        float normalizedDistance = distanceToLight / radius;
        if (normalizedDistance >= 1.0) continue;

        float softness = clamp(Reserved.y, 0.05, 1.0);
        float edge = 1.0 - smoothstep(1.0 - softness, 1.0, normalizedDistance);
        float attenuation = edge / (1.0 + 1.4 * normalizedDistance * normalizedDistance);
        vec3 linearLight = srgbToLinear(colorIntensity.rgb);
        float lightLuma = dot(linearLight, vec3(0.2126, 0.7152, 0.0722));
        linearLight = mix(vec3(lightLuma), linearLight, clamp(EffectData.z, 0.0, 1.5));
        float weight = colorIntensity.a * attenuation * cameraFade;
        vec3 tint = clamp(linearLight / max(dot(linearLight, LUMA), 0.02), vec3(0.0), vec3(3.5)) - 1.0;
        float colorfulness = smoothstep(0.0, 0.6, length(tint));
        accumulatedTint += tint * weight * colorfulness;
        coloredWeight += weight * colorfulness;
        neutralWeight += weight * (1.0 - colorfulness);
        unwarmWeight += weight * LightExtra[index].x;
    }

    if (coloredWeight + unwarmWeight <= 0.0001) {
        fragColor = vec4(max(sceneColor, vec3(0.0)), 1.0);
        return;
    }

    // The block already supplies Minecraft's normal light level. Add the light's color on top of
    // each surface's own color, at the same brightness. Nothing is mixed away: a yellow block under
    // a purple light stays yellow, while gray stone takes the light's color.
    vec3 sceneLinear = srgbToLinear(sceneColor);
    vec3 lightTint = accumulatedTint / max(coloredWeight + NEUTRAL_SHARE * neutralWeight, 1.0e-5);
    float sceneLuma = dot(sceneLinear, LUMA);

    // Shader packs light every block source orange, which turns purple amethyst a dull mauve. Bottled lights
    // are white or colored, so undo that at the same brightness. Vivid orange things (lava, fire) keep their color.
    if (unwarmWeight > 0.0001) {
        const vec3 PACK_BLOCK_LIGHT = vec3(1.0, 0.586, 0.434);
        float warmMax = max(max(sceneLinear.r, sceneLinear.g), sceneLinear.b);
        float orange = sceneLinear.r >= sceneLinear.g && sceneLinear.g >= sceneLinear.b
            ? smoothstep(0.75, 0.95, 1.0 - sceneLinear.b / max(warmMax, 1.0e-5)) : 0.0;
        vec3 unwarmed = sceneLinear / PACK_BLOCK_LIGHT;
        unwarmed *= sceneLuma / max(dot(unwarmed, LUMA), 1.0e-6);
        sceneLinear = mix(sceneLinear, unwarmed, smoothstep(0.0, 1.0, min(unwarmWeight, 1.0)) * (1.0 - orange));
    }
    vec3 ownChroma = sceneLinear - sceneLuma;
    vec3 tintChroma = lightTint * sceneLuma;

    float ownStrength = length(ownChroma);
    float alignment = dot(ownChroma, tintChroma) / max(ownStrength * length(tintChroma), 1.0e-7);
    float sceneMax = max(max(sceneLinear.r, sceneLinear.g), sceneLinear.b);
    float sceneMin = min(min(sceneLinear.r, sceneLinear.g), sceneLinear.b);
    float vivid = smoothstep(0.5, 0.9, 1.0 - sceneMin / max(sceneMax, 1.0e-5));
    // Opposite colors cancel to gray, so a vivid surface takes little of a light that opposes it.
    float opposing = vivid * clamp(0.6 - 0.6 * alignment, 0.0, 1.0);

    float blendAmount = smoothstep(0.0, 1.0, min(coloredWeight, 1.0))
        * clamp(EffectData.x, 0.0, 1.0);
    vec3 chroma = ownChroma + tintChroma * (0.75 * (1.0 - 0.85 * opposing) * blendAmount);
    // A vivid surface never ends up less colorful than it started.
    chroma *= mix(1.0, clamp(ownStrength / max(length(chroma), 1.0e-7), 1.0, 1.6), vivid);

    // Fit into range by easing the color, never the brightness. Keeping a little of every channel
    // preserves texture under strong lights, without dulling colors that were already purer.
    float lowest = min(min(chroma.r, chroma.g), chroma.b);
    float highest = max(max(chroma.r, chroma.g), chroma.b);
    float channelFloor = min(0.12 * sceneLuma, sceneMin);
    float fit = min(1.0, min((sceneLuma - channelFloor) / max(-lowest, 1.0e-7), (1.0 - sceneLuma) / max(highest, 1.0e-7)));
    vec3 result = sceneLuma + chroma * max(fit, 0.0);
    fragColor = vec4(clamp(linearToSrgb(result), 0.0, 1.0), 1.0);
}

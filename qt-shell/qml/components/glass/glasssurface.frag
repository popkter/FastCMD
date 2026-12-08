#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

#ifdef SAMPLE_BACKDROP
layout(binding = 1) uniform sampler2D backdropTexture;
#endif
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;
    vec4 tint;
    vec4 baseColor;
    vec4 outlineColor;
    vec2 uvOrigin;
    vec2 uvAcross;
    vec2 uvDown;
    vec2 touch;
    float radius;
    float cornerPower;
    float refraction;
    float specular;
    float interaction;
    float outlineWidth;
    float contrastLimit;
    float contrastDirection;
    float dark;
};

// Normalize the corner's Lp distance by its gradient. The norm and distance
// match the straight edges where a corner coordinate reaches zero.
vec3 surfaceField(vec2 point)
{
    vec2 halfSize = size * 0.5;
    vec2 side = sign(point + vec2(0.00001));
    vec2 q = abs(point) - halfSize + radius;
    if (min(q.x, q.y) <= 0.0 || radius < 0.001) {
        vec2 normal = q.x > q.y ? vec2(side.x, 0.0) : vec2(0.0, side.y);
        return vec3(max(q.x, q.y) - radius, normal);
    }

    vec2 normalized = q / radius;
    vec2 gradient = pow(normalized, vec2(cornerPower - 1.0));
    float norm = pow(dot(normalized, gradient), 1.0 / cornerPower);
    float magnitude = length(gradient);
    float correction = pow(norm, cornerPower - 1.0) / max(magnitude, 0.000001);
    float distance = radius * (norm - 1.0) * max(1.0, correction);
    return vec3(distance, side * gradient / max(magnitude, 0.000001));
}

vec4 sampleBackdrop(vec2 local)
{
#ifdef SAMPLE_BACKDROP
    vec2 uv = uvOrigin + uvAcross * local.x + uvDown * local.y;
    return texture(backdropTexture, clamp(uv, vec2(0.0), vec2(1.0)));
#else
    return vec4(0.0);
#endif
}

vec3 guardContrast(vec3 color)
{
    if (contrastDirection == 0.0)
        return color;

    vec3 linear = mix(color / 12.92, pow((color + 0.055) / 1.055, vec3(2.4)),
                      step(vec3(0.04045), color));
    float luminance = dot(linear, vec3(0.2126, 0.7152, 0.0722));
    if (contrastDirection < 0.0 && luminance > contrastLimit)
        linear *= contrastLimit / luminance;
    if (contrastDirection > 0.0 && luminance < contrastLimit)
        linear = mix(linear, vec3(1.0), (contrastLimit - luminance) / (1.0 - luminance));

    return mix(linear * 12.92, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
               step(vec3(0.0031308), linear));
}

void main()
{
    vec2 local = qt_TexCoord0 * size;
    vec3 field = surfaceField(local - 0.5 * size);
    float depth = -field.x;
    float aa = clamp(fwidth(depth) * 0.65, 0.18, 1.3);
    float coverage = smoothstep(-aa, aa, depth);
    if (coverage <= 0.0) {
        fragColor = vec4(0.0);
        return;
    }

    // Fade to a flat interior before the closest edge can switch abruptly.
    float bevelWidth = min(max(radius, 2.0), clamp(min(size.x, size.y) * 0.24, 2.0, 13.0));
    float bevel = 1.0 - smoothstep(0.0, bevelWidth, depth);
    vec2 offset = -field.yz * bevel * refraction * (1.0 + 0.28 * interaction);
    vec4 backdrop = sampleBackdrop(qt_TexCoord0 + offset / size);
    // Qt textures are premultiplied. Use the window base only for gaps in a
    // captured page, and preserve DWM through the shared translucent scene.
    backdrop.rgb += baseColor.rgb * baseColor.a * (1.0 - backdrop.a);
    backdrop.a += baseColor.a * (1.0 - backdrop.a);
    vec4 glass = vec4(tint.rgb * tint.a, tint.a) + backdrop * (1.0 - tint.a);
    vec3 body = glass.a > 0.0 ? glass.rgb / glass.a : tint.rgb;

    float facing = dot(field.yz, normalize(vec2(-0.45, -0.9)));
    float rim = 1.0 - smoothstep(0.35, 1.65, depth);
    float sheen = rim * specular * (0.07 + 0.48 * max(facing, 0.0));
    float shade = bevel * specular * (0.035 + 0.085 * max(-facing, 0.0));
    float dome = (0.5 - qt_TexCoord0.y) * specular * 0.045;
    float glow = exp(-length(local - touch) / 39.0) * interaction * 0.045;
    body = mix(body * (1.0 - shade), vec3(1.0), sheen);
    body = clamp(body + vec3(dome * mix(1.0, 0.6, dark) + glow), 0.0, 1.0);
    body = guardContrast(body);

    float alpha = glass.a + sheen * (1.0 - glass.a);
    float border = outlineColor.a * (1.0 - smoothstep(outlineWidth - aa, outlineWidth + aa, depth));
    vec4 material = vec4(outlineColor.rgb * border, border)
        + vec4(body * alpha, alpha) * (1.0 - border);
    fragColor = material * coverage * qt_Opacity;
}

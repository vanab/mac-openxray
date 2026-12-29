#if defined(GBUFFER_OPTIMIZATION) && !defined(USE_MSAA) && !defined(USE_FXAA)
// Only the dedicated skin pass produces this normalized FP16 range.
// Read the same packed value already used by the deferred lighting pass.
bool macSkin(float value)
{
    return abs(value) >= (1.0 / 2048.0) && abs(value) < 0.125;
}

float3 macResolveSkin(float3 color, float2 uv, float packedLight)
{
    if (!macSkin(packedLight))
        return color;
    int2 size = textureSize(s_image, 0);
    int2 p = int2(uv * float2(size));
    if (any(lessThan(p, int2(1))) || any(greaterThanEqual(p, size-int2(1))))
        return color;
    float3 mean = 0.25 * (
        texelFetchOffset(s_image, p, 0, int2(-1,  0)).rgb +
        texelFetchOffset(s_image, p, 0, int2( 1,  0)).rgb +
        texelFetchOffset(s_image, p, 0, int2( 0, -1)).rgb +
        texelFetchOffset(s_image, p, 0, int2( 0,  1)).rgb);
    // Limit isolated changes, leaving fine texture and silhouettes intact.
    float contrast = abs(dot(mean - color, float3(0.25, 0.6, 0.15)));
    if (contrast < 0.018 ||
        !macSkin(texelFetchOffset(s_position, p, 0, int2(-1,  0)).w) ||
        !macSkin(texelFetchOffset(s_position, p, 0, int2( 1,  0)).w) ||
        !macSkin(texelFetchOffset(s_position, p, 0, int2( 0, -1)).w) ||
        !macSkin(texelFetchOffset(s_position, p, 0, int2( 0,  1)).w))
        return color;
    return mix(color, mean, 0.78 * (1.0 - 0.018 / contrast));
}
#endif

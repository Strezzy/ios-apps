#include <metal_stdlib>
#include <SwiftUI/SwiftUI.h>
using namespace metal;

// Short-lived spatial refraction. Endpoints are exact identity transforms.
// Amplitude never exceeds 14 points, below SwiftUI's 18-point sample budget.
[[ stitchable ]] float2 driftRefraction(float2 position, float2 size,
                                        float progress, float incoming) {
    float p = clamp(progress, 0.0f, 1.0f);
    if (p <= 0.0f || p >= 1.0f) return position;
    float2 uv = position / max(size, float2(1.0f));
    float envelope = sin(p * M_PI_F);
    float front = (incoming > 0.5f ? 1.0f - p : p);
    float band = exp(-pow((uv.y - front) * 3.8f, 2.0f));
    float horizontal = sin(uv.y * 8.0f + p * 4.0f) * 10.0f;
    float vertical = cos(uv.x * 6.0f - p * 3.0f) * 5.0f;
    return position + float2(horizontal, vertical) * band * envelope;
}

// A single gentle wave starts near the save control and dissipates in 650ms.
[[ stitchable ]] float2 driftSaveRipple(float2 position, float2 size, float progress) {
    float p = clamp(progress, 0.0f, 1.0f);
    if (p <= 0.0f || p >= 1.0f) return position;
    float2 origin = float2(size.x * 0.40f, size.y * 0.90f);
    float2 delta = position - origin;
    float distance = length(delta);
    float radius = p * max(length(size), 1.0f) * 1.1f;
    float waveDistance = distance - radius;
    float band = exp(-pow(waveDistance / 80.0f, 2.0f));
    float amplitude = sin(waveDistance * 0.055f) * band * (1.0f - p) * 5.0f;
    return position + delta / max(distance, 1.0f) * amplitude;
}

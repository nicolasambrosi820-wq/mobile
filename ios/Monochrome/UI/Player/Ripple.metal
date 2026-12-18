#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Water-like ripple that spreads from `origin` (Apple's sample shader, tuned softer).
[[ stitchable ]]
half4 coverRipple(float2 position, SwiftUI::Layer layer, float2 origin, float time,
                  float amplitude, float frequency, float decay, float speed) {
    float distance = length(position - origin);
    float delay = distance / speed;
    time -= delay;
    time = max(0.0, time);
    float rippleAmount = amplitude * sin(frequency * time) * exp(-decay * time);
    float2 n = normalize(position - origin + 0.0001);
    float2 newPosition = position + rippleAmount * n;
    half4 color = layer.sample(newPosition);
    color.rgb += 0.25 * (rippleAmount / amplitude) * color.a;
    return color;
}

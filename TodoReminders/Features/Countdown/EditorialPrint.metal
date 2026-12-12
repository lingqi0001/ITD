#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// One-ink press simulation for the editorial poster (Android EditorialPoster.kt PrintShader): the photo is
// levelled, then either screened into 45° halftone dots whose size follows the tone, or laid down as riso ink
// with fine stochastic grain and uneven coverage. Highlights stay paper, shadows become solid ink.
// Used as a SwiftUI colorEffect; `p` is in points of the poster, colors are premultiplied.

static float editorialHash(float2 q) {
    return fract(sin(dot(q, float2(12.9898, 78.233))) * 43758.5453);
}

[[ stitchable ]] half4 editorialPrint(float2 p, half4 c, float2 levels, half4 paper, half4 ink, float cell, float halftone, float grain) {
    if (c.a < 0.002h) {
        return half4(0.0h);
    }
    float3 rgb = float3(c.rgb) / float(c.a);
    float l = dot(rgb, float3(0.299, 0.587, 0.114));
    float t = clamp((l - levels.x) / max(levels.y - levels.x, 0.05), 0.0, 1.0);
    float amt = 1.0 - t;
    amt = amt * amt * (3.0 - 2.0 * amt);
    float cov;
    if (halftone > 0.5) {
        float2 q = float2(p.x * 0.7071 - p.y * 0.7071, p.x * 0.7071 + p.y * 0.7071) / cell;
        float2 f = fract(q) - 0.5;
        float d = length(f);
        float r = sqrt(amt) * 0.72;
        // About one device pixel of anti-aliasing at 3x.
        float aa = 0.3 / cell;
        cov = 1.0 - smoothstep(r - aa, r + aa, d);
    } else {
        float n = editorialHash(floor(p / grain));
        float blot = editorialHash(floor(p / (grain * 9.0)));
        float a2 = clamp(amt * (0.92 + 0.16 * blot), 0.0, 1.0);
        cov = smoothstep(n - 0.18, n + 0.18, a2 * 1.08 - 0.04);
    }
    half4 outColor = mix(paper, ink, half(cov));
    return half4(outColor.rgb, 1.0h) * c.a;
}

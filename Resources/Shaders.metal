// Port of the "PS3 XMB V2" Wallpaper Engine scene (Steam Workshop 2538713679), for personal use.
// The composite shader is a line-for-line port of shaders/xmb.frag from the KDE port; the particle
// shader reproduces Qt Quick's ImageParticle (TABLE mode) output and blending.
#include <metal_stdlib>
using namespace metal;

#define PI 3.14159265359
#define PI_INV 0.318309886

struct U {
    float4 tint;        // wave colour
    float time;         // seconds
    float freqC;        // wave freq (0.1)
    float freqT;        // twist freq (0.236)
    float month;        // 1-12
    float night;        // 0 = day, 1 = night
    float texelY;       // 1 / height (logical pixels)
    float sparkleGain;
    float bokehGain;
    float2 texel;       // 1 / size (logical pixels)
    float blurPx;
    float waveMid;
    float waveAmp;
    float waveThick;
    float pad0, pad1;
};

struct VOut { float4 pos [[position]]; float2 uv; };

vertex VOut fsVert(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);   // y = 0 at the top, like qt_TexCoord0
    return o;
}

static float waveCenter(float x, constant U& u) {
    x = 1.0 - x;
    float y = 0.0;
    y += 0.15 * cos(x * 2.2 - u.time * u.freqC);
    y += 0.02 * cos(x * 2.2 + u.time * u.freqC);
    y += 0.07 * cos(2.5 * (x * 2.2 + u.time * u.freqC));
    y += 0.01 * cos(2.5 * (x * 2.2 - u.time * u.freqC));
    return u.waveMid + y * u.waveAmp;
}

static float waveDensity(float x, float theta, constant U& u) {
    float a = 2.5 * theta - 0.9425 * PI_INV * (u.freqT * u.time - 16.778 * x);
    float b = 3.5 * theta - 0.6283 * PI_INV * (u.freqT * u.time - 13.167 * x);
    return -0.00047 * (sin(a) * cos(b) + cos(a) * sin(b)) -
            0.000422 * (sin(theta - u.freqT * u.time + PI_INV * 4.5708 * x)) *
            (cos(u.freqT * u.time - 28.16 * PI_INV * x) + 3.545);
}

// The original's "smooth_threshold" (0.46 / 6 / 4.65 / 1.13) on the sparkle layer
static float3 sparkleAt(float2 p, texture2d<float> t, sampler s, constant U& u) {
    float3 c = t.sample(s, p).rgb * u.sparkleGain;
    float b = dot(c, float3(0.2126, 0.7152, 0.0722));
    float m = pow(clamp((b - 0.46) * 6.0, 0.0, 1.0), 4.65);
    return c * m * 1.13;
}

static float3 sparkleBlurred(float2 p, texture2d<float> t, sampler s, constant U& u) {
    float3 sum = sparkleAt(p, t, s, u) * 2.0;
    float w = 2.0;
    for (int i = 0; i < 8; i++) {
        float a = float(i) * 0.785398;
        float2 d = float2(cos(a), sin(a)) * u.blurPx * u.texel;
        sum += sparkleAt(p + d * 0.5, t, s, u) * 1.5 + sparkleAt(p + d + float2(-d.y, d.x) * 0.38, t, s, u);
        w += 2.5;
    }
    return sum / w * 1.6;
}

fragment float4 compositeFrag(VOut in [[stage_in]], constant U& u [[buffer(0)]],
                              texture2d<float> dayTex [[texture(0)]], texture2d<float> nightTex [[texture(1)]],
                              texture2d<float> sparkleTex [[texture(2)]], texture2d<float> bokehTex [[texture(3)]],
                              texture2d<float> customTex [[texture(4)]],
                              sampler s [[sampler(0)]]) {
    float2 uv = in.uv;

    // background
    float xstart = (u.month - 1.0 + 0.015625) / 12.0;
    float2 buv = float2(uv.x / 12.375 + xstart, uv.y);
    float3 bg = mix(dayTex.sample(s, buv).rgb, nightTex.sample(s, buv).rgb, u.night);
    if (u.month < 0.5)   // 0 = colours taken from the Mac's previous wallpaper
        bg = customTex.sample(s, uv).rgb * (1.0 - 0.45 * u.night);

    // wave
    float brightness = 0.0;
    float y_adj = uv.y - waveCenter(uv.x, u);
    float radius = (0.27 * cos(uv.x * 3.0 - u.time * u.freqT) + 0.1 * cos(uv.x * 2.0 - u.time * u.freqT * 0.75) + 0.75) * 0.10 * u.waveThick;
    float y_abs = abs(y_adj);
    if (y_abs <= radius) {
        float theta = asin(clamp(y_adj / radius, -1.0, 1.0));
        float side1 = abs(waveDensity(uv.x, theta, u)) + 0.0005;
        float side2 = abs(waveDensity(uv.x, PI - theta, u));
        brightness = side1 * 100.0 + side2 * 80.0;
        brightness = clamp(brightness * brightness * 2.9, 0.0, 1.0);
        if (y_abs > radius - u.texelY)
            brightness *= (radius - y_abs) / u.texelY;
    }

    float3 c = bg + brightness * u.tint.rgb;
    c += sparkleBlurred(uv, sparkleTex, s, u) + bokehTex.sample(s, uv).rgb * u.bokehGain;
    return float4(clamp(c, 0.0, 1.0), 1.0);
}

// --- particles (Qt ImageParticle, TABLE mode) -------------------------------------------------
struct P { float2 c; float size; float pad; float4 color; };   // color = vColor * fade * colortable(t)
struct PV { float4 pos [[position]]; float2 tc; float4 color; };

vertex PV particleVert(uint vid [[vertex_id]], uint iid [[instance_id]],
                       const device P* ps [[buffer(0)]], constant float2& view [[buffer(1)]]) {
    P p = ps[iid];
    float2 corner = float2(vid & 1, vid >> 1);
    float2 pos = p.c + p.size * (corner - 0.5);
    PV o;
    o.pos = float4(pos.x / view.x * 2.0 - 1.0, 1.0 - pos.y / view.y * 2.0, 0.0, 1.0);
    o.tc = corner;
    o.color = p.color;
    return o;
}

fragment float4 particleFrag(PV in [[stage_in]], texture2d<float> tex [[texture(0)]], sampler s [[sampler(0)]]) {
    return tex.sample(s, in.tc) * in.color;
}

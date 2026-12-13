// Cature's Core Image kernels, written in Metal Shading Language.
// Compiled with -fcikernel / linked with -cikernel into default.metallib (see project.yml).
//
// The grain and fusion maths mirror the CPU reference implementations in
// Packages/CatureCore (GrainModel.swift, FusionMath.swift), which are unit-tested.

#include <CoreImage/CoreImage.h>
using namespace metal;

extern "C" { namespace coreimage {

// ---------------------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------------------

static inline float catureHash(int x, int y, int seed) {
    uint h = uint(x) * 0x27d4eb2du;
    h ^= uint(y) * 0x85ebca6bu;
    h ^= uint(seed) * 0xc2b2ae35u;
    h ^= h >> 15; h *= 0x2c1b3c6du;
    h ^= h >> 12; h *= 0x297a2d39u;
    h ^= h >> 15;
    return float(h & 0xFFFFFFu) / 16777216.0;
}

static inline float catureValueNoise(float2 p, int seed) {
    float2 f = floor(p);
    int ix = int(f.x), iy = int(f.y);
    float2 t = p - f;
    float2 u = t * t * (3.0 - 2.0 * t);
    float a = catureHash(ix, iy, seed), b = catureHash(ix + 1, iy, seed);
    float c = catureHash(ix, iy + 1, seed), d = catureHash(ix + 1, iy + 1, seed);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y) * 2.0 - 1.0;
}

static inline float catureGrainLayer(float2 p, float size, float roughness, int seed) {
    float s = max(size, 0.25);
    float fine = catureValueNoise(p / s, seed);
    float coarse = catureValueNoise(p / (s * 2.7) + float2(17.3, -9.1), seed + 101);
    float micro = catureValueNoise(p / (s * 0.5) + float2(-3.7, 5.9), seed + 211);
    float v = fine * (1.0 - 0.35 * roughness) + coarse * roughness * 0.9 + micro * 0.35;
    return v / (1.0 + 0.55 * roughness);
}

static inline float catureSmooth(float e0, float e1, float x) {
    float t = clamp((x - e0) / (e1 - e0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

// ---------------------------------------------------------------------------------------
// Film grain. Input and output are display-linear; grain is added in a perceptual
// (gamma 2.2) domain so its visibility tracks print density.
//   seeds     : three per-photo seeds
//   shape     : (amplitude, size, roughness, chroma)
//   response  : (shadowBias, 1 / renderScale)
// ---------------------------------------------------------------------------------------
float4 catureGrain(sample_t s, float3 seeds, float4 shape, float2 response, destination dest) {
    float amplitude = shape.x, size = shape.y, roughness = shape.z, chroma = shape.w;
    float2 p = dest.coord() * response.y;
    int s0 = int(seeds.x), s1 = int(seeds.y) + 4099, s2 = int(seeds.z) + 8209;

    float shared = catureGrainLayer(p, size, roughness, s0);
    float r = mix(shared, catureGrainLayer(p, size, roughness, s1), chroma);
    float b = mix(shared, catureGrainLayer(p, size * 1.15, roughness, s2), chroma);

    float3 e = pow(max(s.rgb, float3(0.0)), float3(1.0 / 2.2));
    float luma = clamp(dot(e, float3(0.2627, 0.6780, 0.0593)), 0.0, 1.0);
    float peak = mix(0.5, 0.3, response.x);
    float w = luma < peak ? catureSmooth(-0.12, peak, luma) : 1.0 - catureSmooth(peak, 1.12, luma) * 0.9;
    w = (0.25 + 0.75 * w) * amplitude;

    e += float3(r, shared, b) * w;
    return float4(pow(max(e, float3(0.0)), float3(2.2)), s.a);
}

// ---------------------------------------------------------------------------------------
// Halation source: the light that passes through the emulsion, reflects off the film base
// and re-exposes the red-sensitive layer. Returns scatter energy (scene-linear) to be
// blurred and tinted. params = (threshold, falloff in stops).
// ---------------------------------------------------------------------------------------
float4 catureHalationSource(sample_t s, float2 params) {
    float l = max(max(s.r, s.g), s.b);
    float stops = log2(max(l, 1e-6) / params.x);
    float w = catureSmooth(0.0, params.y, stops);
    float energy = min(max(l - params.x, 0.0) * w, 64.0);
    return float4(energy, energy, energy, 1.0);
}

// Compositing helpers with explicit alpha handling (the result always keeps the base alpha).
float4 catureAddTinted(sample_t base, sample_t glow, float3 gain) {
    return float4(base.rgb + glow.rgb * gain, base.a);
}

float4 catureMix(sample_t a, sample_t b, float t) {
    return float4(mix(a.rgb, b.rgb, t), a.a);
}

// ---------------------------------------------------------------------------------------
// Cinematic Fusion. Frames are already aligned and normalised to the reference exposure.
// biases = exposure bias (stops) of frames a and b relative to the reference.
// ---------------------------------------------------------------------------------------
static inline float catureClipWeight(float raw) { return 1.0 - catureSmooth(0.80, 0.98, raw); }

static inline float catureGhostWeight(float reference, float candidate, float bias) {
    float sigma = 0.02 + 0.12 * max(reference, 0.0) * max(1.0, exp2(-bias * 0.5));
    return 1.0 - catureSmooth(2.0, 4.0, abs(candidate - reference) / sigma);
}

float4 catureFuse3(sample_t ref, sample_t a, sample_t b, float2 biases, float sensorWhite) {
    float refL = max(max(ref.r, ref.g), ref.b);
    float refClip = catureClipWeight(refL / sensorWhite);

    float aL = max(max(a.r, a.g), a.b), bL = max(max(b.r, b.g), b.b);
    float wRef = refClip;
    float wA = catureClipWeight(aL * exp2(biases.x) / sensorWhite) * exp2(biases.x)
             * mix(1.0, catureGhostWeight(refL, aL, biases.x), refClip);
    float wB = catureClipWeight(bL * exp2(biases.y) / sensorWhite) * exp2(biases.y)
             * mix(1.0, catureGhostWeight(refL, bL, biases.y), refClip);

    float total = wRef + wA + wB;
    float3 darkest = biases.x <= biases.y ? (biases.x < 0.0 ? a.rgb : ref.rgb) : (biases.y < 0.0 ? b.rgb : ref.rgb);
    float3 merged = total < 1e-6 ? darkest : (ref.rgb * wRef + a.rgb * wA + b.rgb * wB) / total;
    return float4(merged, 1.0);
}

float4 catureFuse2(sample_t ref, sample_t a, float bias, float sensorWhite) {
    float refL = max(max(ref.r, ref.g), ref.b);
    float refClip = catureClipWeight(refL / sensorWhite);
    float aL = max(max(a.r, a.g), a.b);
    float wA = catureClipWeight(aL * exp2(bias) / sensorWhite) * exp2(bias) * mix(1.0, catureGhostWeight(refL, aL, bias), refClip);
    float total = refClip + wA;
    float3 merged = total < 1e-6 ? (bias < 0.0 ? a.rgb : ref.rgb) : (ref.rgb * refClip + a.rgb * wA) / total;
    return float4(merged, 1.0);
}

// 1 where a candidate frame disagrees with the reference (subject motion), 0 elsewhere.
// Averaged over the frame to decide whether fusion is safe.
float4 catureGhostMask(sample_t ref, sample_t cand, float bias, float sensorWhite) {
    float refL = max(max(ref.r, ref.g), ref.b);
    float cL = max(max(cand.r, cand.g), cand.b);
    float valid = catureClipWeight(refL / sensorWhite) * catureClipWeight(cL * exp2(bias) / sensorWhite);
    float g = (1.0 - catureGhostWeight(refL, cL, bias)) * valid;
    return float4(g, g, g, 1.0);
}

// ---------------------------------------------------------------------------------------
// Optical vignette (cos^4-like falloff). geometry = (centerX, centerY, radius, amount).
// ---------------------------------------------------------------------------------------
float4 catureVignette(sample_t s, float4 geometry, destination dest) {
    float d = distance(dest.coord(), geometry.xy) / geometry.z;
    float c = 1.0 / (1.0 + d * d);
    float falloff = c * c;
    float gain = geometry.w >= 0.0 ? mix(1.0, falloff, geometry.w) : mix(1.0, 2.0 - falloff, -geometry.w);
    return float4(s.rgb * gain, s.a);
}

// ---------------------------------------------------------------------------------------
// Lateral chromatic aberration: red and blue are magnified slightly differently.
// geometry = (centerX, centerY, amount).
// ---------------------------------------------------------------------------------------
float4 catureChromaticAberration(sampler src, float3 geometry, destination dest) {
    float2 c = dest.coord();
    float2 off = c - geometry.xy;
    float4 g = src.sample(src.transform(c));
    float r = src.sample(src.transform(geometry.xy + off * (1.0 + geometry.z))).r;
    float b = src.sample(src.transform(geometry.xy + off * (1.0 - geometry.z))).b;
    return float4(r, g.g, b, g.a);
}

// ---------------------------------------------------------------------------------------
// Dust and scratches on the negative. params = (dust, scratches, 1 / renderScale, seed).
// ---------------------------------------------------------------------------------------
float4 catureDust(sample_t s, float4 params, destination dest) {
    float2 p = dest.coord() * params.z;
    int seed = int(params.w);
    float3 c = s.rgb;

    // Dust: sparse specks on a jittered cell grid, two sizes.
    for (int layer = 0; layer < 2; layer++) {
        float cell = layer == 0 ? 90.0 : 260.0;
        float2 g = floor(p / cell);
        int gx = int(g.x), gy = int(g.y);
        float present = catureHash(gx, gy, seed + 31 * layer);
        if (present < params.x * (layer == 0 ? 0.10 : 0.22)) {
            float2 center = (g + float2(catureHash(gx, gy, seed + 7), catureHash(gx, gy, seed + 13))) * cell;
            float radius = (layer == 0 ? 1.2 : 2.6) * (0.6 + catureHash(gx, gy, seed + 19));
            float d = distance(p, center);
            float speck = 1.0 - catureSmooth(radius * 0.6, radius, d);
            float bright = catureHash(gx, gy, seed + 23) > 0.35 ? 1.0 : 0.0; // dust on a negative prints white
            c = mix(c, bright > 0.5 ? float3(0.92) : c * 0.25, speck * 0.85);
        }
    }

    // Scratches: thin vertical lines that wander slightly and break up along their length.
    float column = 520.0;
    float gxf = floor(p.x / column);
    int gxi = int(gxf);
    if (catureHash(gxi, 0, seed + 41) < params.y * 0.5) {
        float x0 = (gxf + catureHash(gxi, 1, seed + 43)) * column;
        float wander = catureValueNoise(float2(p.y / 400.0, float(gxi)), seed + 47) * 3.0;
        float d = abs(p.x - x0 - wander);
        float line = 1.0 - catureSmooth(0.4, 1.3, d);
        float broken = catureSmooth(-0.2, 0.3, catureValueNoise(float2(p.y / 160.0, float(gxi) * 3.1), seed + 53));
        c = mix(c, float3(0.9), line * broken * 0.6 * params.y);
    }
    return float4(c, s.a);
}

// ---------------------------------------------------------------------------------------
// Light leak: warm fogging that enters from one edge of the frame.
// geometry = (width, height, amount, seed).
// ---------------------------------------------------------------------------------------
float4 catureLightLeak(sample_t s, float4 geometry, destination dest) {
    float2 uv = dest.coord() / geometry.xy;
    int seed = int(geometry.w);
    float side = catureHash(seed, 1, 77);
    float pos = catureHash(seed, 2, 77);
    float edge = side < 0.5 ? uv.x : 1.0 - uv.x;
    float along = uv.y - (0.2 + 0.6 * pos);
    float wobble = catureValueNoise(float2(uv.y * 3.0, uv.x * 2.0), seed + 5) * 0.12;
    float reach = 0.28 + 0.25 * catureHash(seed, 3, 77);
    float leak = (1.0 - catureSmooth(0.0, reach, edge + wobble)) * exp(-along * along * 5.0);
    float3 hot = float3(1.0, 0.36, 0.08), core = float3(1.0, 0.82, 0.45);
    float3 colour = mix(hot, core, leak * leak);
    float3 add = colour * leak * geometry.z * 0.9;
    // Screen blend keeps the leak from clipping what is underneath.
    float3 c = 1.0 - (1.0 - clamp(s.rgb, 0.0, 1.0)) * (1.0 - clamp(add, 0.0, 1.0));
    return float4(c, s.a);
}

// ---------------------------------------------------------------------------------------
// Viewfinder aids
// ---------------------------------------------------------------------------------------

// Focus peaking: highlights pixels with strong local luminance gradient.
float4 catureFocusPeaking(sampler src, float threshold, float3 colour, destination dest) {
    float2 c = dest.coord();
    float3 w = float3(0.2126, 0.7152, 0.0722);
    float4 centre = src.sample(src.transform(c));
    float l = dot(src.sample(src.transform(c + float2(-1.0, 0.0))).rgb, w);
    float r = dot(src.sample(src.transform(c + float2(1.0, 0.0))).rgb, w);
    float u = dot(src.sample(src.transform(c + float2(0.0, 1.0))).rgb, w);
    float d = dot(src.sample(src.transform(c + float2(0.0, -1.0))).rgb, w);
    float m = dot(centre.rgb, w);
    float lap = abs(4.0 * m - l - r - u - d);
    float edge = catureSmooth(threshold, threshold * 2.0, lap);
    return float4(mix(centre.rgb, colour, edge), centre.a);
}

// Zebra stripes over anything brighter than the threshold. params = (threshold, stripe period, phase).
float4 catureZebra(sample_t s, float3 params, destination dest) {
    float m = max(max(s.r, s.g), s.b);
    float2 c = dest.coord();
    float stripe = step(0.5, fract((c.x + c.y + params.z) / params.y));
    float on = step(params.x, m) * stripe;
    return float4(mix(s.rgb, float3(0.02), on), s.a);
}

}} // namespace coreimage, extern "C"

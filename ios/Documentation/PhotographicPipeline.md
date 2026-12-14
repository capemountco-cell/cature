# Cature photographic pipeline

This document describes how a capture becomes a finished photograph. It follows the source:
the pointwise colour science is `Packages/CatureCore` (`Pipeline/ResolvedLook.swift`,
`Pipeline/ColorPipeline.swift`, `Pipeline/LookLUT.swift`), the GPU graph is
`CatureApp/Processing/LookRenderer.swift`, and the custom kernels are
`CatureApp/Metal/CatureKernels.ci.metal`.

## Design in one paragraph

All colour and tone decisions are written once, in plain Swift, as a CPU reference
(`ResolvedLook.applyLook`). That function is unit-tested. On device it is not run per pixel:
it is evaluated at every node of a 3D lookup table, and the GPU applies that table with the
stock `CIColorCube` filter. Spatial effects (blur-based scattering, grain, vignette, defects)
are Core Image filters and small Metal kernels around the table. The originals are never
modified; a photograph's look is a film profile plus a set of edit parameters, re-rendered on demand.

## Working space

- Extended linear ITU-R BT.2020, D65 (`CGColorSpace.extendedLinearITUR_2020`), half-float (`RGBAh`).
- Scene-linear values use 18% grey = 0.18; highlights are kept above 1.0 until the look is applied.
- Output gamuts: Display P3 (default) or sRGB. The look returns display-linear values in the
  BT.2020 container, already compressed into the chosen gamut; Core Image encodes them on output.

## What the RAW decoder does, and what Cature does

RAW files (Bayer DNG, ProRAW DNG, imported RAW) are decoded by Apple's `CIRAWFilter`.

**Done by the system decoder:** black-level subtraction, sensor normalisation and linearisation,
demosaicing, lens shading / distortion correction from DNG opcodes (`isLensCorrectionEnabled = true`
where supported), the camera-to-XYZ colour matrices with as-shot white balance, baseline exposure,
and noise reduction at the amounts Cature asks for (luminance `0.6 × slider`, colour
`0.35 + 0.65 × slider`, slider default 0.35).

**Switched off:** the decoder's tone curve (`boostAmount = 0`), shadow boost
(`boostShadowAmount = 0`), gamut mapping, sharpening (`sharpnessAmount = 0`) and, for ProRAW,
Apple's local tone map (`localToneMapAmount = 0`). `extendedDynamicRangeAmount = 2` keeps
highlights above 1.0. The result is scene-linear data.

**Cature's own, after that point:** chromatic adaptation and exposure, film colour response,
density, the tone curve, perceptual colour, gamut compression, halation/bloom/diffusion, grain,
sharpening and local contrast, and (for brackets) the exposure merge.

Cature does not implement its own demosaic.

## Stage order

Numbers match the comments in the source.

### Linear pre-transform (`preMatrix`, a `CIColorMatrix`)

- Exposure gain `2^(edit exposure + profile exposureBias × intensity)`.
- White balance: a Bradford chromatic adaptation between a Planckian illuminant (Krystek's
  approximation, with a green–magenta shift) and a 6504 K reference. The shift in mired is
  `profile warmth × intensity + temperature × 1.5 + padX × 40`. At zero shift the matrix is
  exactly the identity. The matrix is normalised so that grey keeps its luminance: white balance
  never changes exposure.

### Spatial effects in scene-linear light (GPU)

1. Lens softness (Gaussian blur), soft focus (blend with a wide blur), lateral chromatic
   aberration (`catureChromaticAberration`: red and blue magnified differently).
2. **Halation.** `catureHalationSource` extracts the energy above a threshold with a soft knee
   measured in stops. It is blurred at two radii (a core at 0.45× and a skirt at 1.6× the profile
   radius, which is a fraction of the long edge), mixed, and added back mostly to red with a
   weaker orange (red+green) component and almost no blue.
3. **Bloom.** The same extraction with a higher threshold, blurred at 3% and 0.8% of the long
   edge, added neutrally.
4. **Diffusion.** A blend towards a 2%-of-long-edge blur.

Because these run before the tone curve, scattered light rolls off through the shoulder like the
rest of the picture.

### The look (3D LUT of `applyLook`)

1. **Print balance and crosstalk.** Per-channel gains (normalised to keep luminance) and a
   neutral-preserving 3×3 inter-layer mixing matrix built from six off-diagonal coefficients.
2. **Monochrome.** Weighted channel mix for black-and-white profiles.
3. **Shadows / highlights / dynamic range** in log2 exposure relative to 18% grey. The same gain
   is applied to all three channels, so colour ratios are preserved.
4. **Subtractive density.** Colour ratios are raised to the power `1 + density` around a smooth
   maximum of the channels, so saturated colours become darker and richer rather than brighter.
5. **Tone curve** (below), evaluated per channel and in a hue-preserving form; the two are blended
   by the profile's `perChannelMix`.
6. **Perceptual colour in OKLab:** saturation, vibrance (weighted to low chroma, reduced on skin),
   highlight desaturation, eight hue bands (hue, saturation, luminance; neighbouring bands
   interpolate as a partition of unity), a skin zone centred near 55° with its own hue /
   saturation / luminance controls and band protection, shadow / highlight / overall tints,
   three grading wheels with a balance pivot, midtone contrast.
7. **Display finishing:** whites, blacks, black point; user curves (luma and per channel) as
   monotone cubic (Fritsch–Carlson) splines in the sRGB-encoded domain.
8. **Gamut compression** into the output gamut: components further than 85% of the way from the
   achromatic axis are compressed with a `tanh` roll-off, then clamped to 0…1.

### Tone curve

Defined on scene exposure `t = x / 0.18` and returning display-linear output. With `m` the
normalised mid-grey output, `γ` the contrast (log-log slope at mid-grey), `toe` and `shoulder`
the profile parameters:

- Toe, `t < 1`: `y = m · t^(γ + toe · (1 − t))`
- Shoulder, `t ≥ 1`: `u = (t^shoulder − 1) · a`, `y = m + (1 − m) · u / (u + 1)` (Naka–Rushton form),
  with `a = m·γ / ((1 − m)·shoulder)` so value and slope match at mid-grey.
- Output: `blackLift + (whiteLevel − blackLift) · y`.

The curve is monotonic and approaches `whiteLevel` asymptotically, so highlights roll off rather
than clip. Per-channel curves multiply `γ` by the profile's `channelContrast`. The hue-preserving
branch scales colour ratios around the curve's black so lifted blacks stay neutral.

### After the look (display-linear, GPU)

5. Clarity and texture (unsharp masks at 1.8% and ~0.22% of the long edge), output sharpening
   (`CISharpenLuminance`).
6. Vignette (`catureVignette`, a cos⁴-like falloff), dust and scratches, light leak.
7. **Grain** (`catureGrain`).
8. Geometry: flips, quarter turns, keystone, straighten, crop.
9. Date stamp.

## The LUT bake

- Shaper for scene-linear sources: clamp to 0…32, divide by 32, power 1/5. For display-referred
  sources: 0…1, power 1/2.2. On the GPU this is `CIColorClamp` → scale → `CIGammaAdjust` → `CIColorCube`.
- Size 33 while a control is moving and for the viewfinder, 64 for settled previews and exports.
  Baked LUTs are cached (six most recent).
- Measured against the CPU reference in the unit tests at size 64: mean error about 0.0017 and
  worst case about 0.026 in display-encoded units. A 32³ bake took about 16 ms in a release build
  on the Linux development machine.

## Processed sources (HEIC, JPEG, the viewfinder feed)

An already tone-mapped picture cannot be treated as scene-linear. It is first un-rendered through
the numerical inverse of a fixed neutral curve (`InverseDisplayTransform`: contrast 1.15,
shoulder 1.6, toe 0.2) inside the LUT, then follows the same stages. This is an approximation:
whatever tone mapping and sharpening the source already had cannot be undone. Halation and bloom
thresholds are lowered for these sources because their values stop at 1.0.

## Grain model

- Three octaves of value noise per layer (fine, coarse weighted by roughness, micro), from an
  integer lattice hash.
- One shared layer drives green; red and blue blend between the shared layer and their own
  layers by `chroma` (0 = monochrome grain, 1 = independent dye-layer grain).
- Amplitude follows display-encoded luminance: strongest in the lower midtones, weaker in
  highlights and deep blacks; `shadowBias` moves the peak.
- Added in a gamma-2.2 domain so visibility tracks print density.
- Generated in reference-frame coordinates (4032 px long edge), so a small preview and the full
  export of one photograph show the same structure, and seeded from the photograph's identifier
  so it is stable across sessions.
- The CPU reference (`GrainModel`) is unit-tested; the Metal kernel mirrors the same maths.

## Cinematic Fusion

A bracket of Bayer RAW frames merged by Cature, not by the system.

- **Bracket.** Up to three frames, reference first. Nominal biases are `[0, −2, +1.5]` EV
  (`[0, −1.5, +1.5]` in low light), or `[0, −2]` / `[0, +1.5]` when only two frames are available.
  In auto exposure these are exposure-target biases; in manual exposure the shutter time is
  scaled. The real offset of each frame is then measured from its EXIF exposure time × ISO.
- **Normalisation.** Each frame is divided by `2^bias`, so all frames describe the same scene radiance.
- **Registration.** Translation only, from Vision's `VNTranslationalImageRegistrationRequest` on
  tone-compressed thumbnails.
- **Weights per pixel.** Clip confidence (falls from 0.80 to 0.98 of the sensor range) × relative
  signal-to-noise (`2^bias`). The sensor white level is estimated from the brightest value in the
  reference frame.
- **Ghost handling.** A non-reference frame is rejected where it differs from the reference by
  more than a noise-scaled tolerance, except where the reference itself is clipped.
- **Result.** A weighted mean in scene-linear light. It is not tone mapped separately; it enters
  the pipeline as a single cleaner, less clipped frame.
- **Fallbacks to the reference frame:** only one frame delivered; registration shift above 4% of
  the long edge; more than 35% of the frame flagged as moving; the merge kernel unavailable. Before
  capture, the planner also drops to a single frame when the flash is on, the device reports a
  serious thermal state, or the camera cannot bracket RAW. The reason is stored with the photograph.

## Capture modes and what is really recorded

| Mode | Recorded | Provenance |
|---|---|---|
| Natural RAW | One Bayer RAW DNG | Demosaiced by the system RAW decoder; colour, tone and texture by Cature. |
| Cinematic Fusion | 2–3 Bayer RAW DNGs | Merged by Cature's fusion maths, then as above. |
| ProRAW | Apple ProRAW DNG | A linear DNG that already contains Apple's multi-frame fusion and noise reduction; Apple's local tone map is not applied. |
| Standard | HEIC (JPEG if HEVC is unavailable) | Apple's tone mapping and sharpening are baked in; Cature's look is applied on top through the inverse display transform. |

If the requested mode is not available on the current camera, the planner falls back
(Bayer RAW → ProRAW → HEIC) and the photograph carries the reason.

## Known limitations

- Captures use the session's default photo dimensions (12 MP on current iPhones). 48 MP capture
  is not enabled.
- No custom demosaic: the system RAW decoder does it.
- Fusion is an exposure merge of two or three frames with translation-only alignment. It is not a
  burst-stacking pipeline and does not handle rotation or parallax.
- The viewfinder look is applied to the processed video feed (a display-referred source, LUT size
  33, no grain or defects). It approximates, and does not equal, the developed RAW result.
- The inverse display transform is a fixed neutral curve, not a model of any particular source.
- Film profiles are hand-authored parameter sets, not measurements of film stocks
  (see [FilmProfiles.md](FilmProfiles.md)).
- None of the GPU path has been run on a device or simulator yet; see
  [DeviceTestingChecklist.md](DeviceTestingChecklist.md).

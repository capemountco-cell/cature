# NightBench

Runs Silver's real look code (`Packages/CatureCore`) over public low-light photographs and
scores what it does to them. Used to calibrate how auto look handles night scenes
(`NightCalibration` in `CatureCore/Analysis/NightCalibration.swift`).

```sh
Tools/NightBench/run.sh            # macOS or Linux with Swift 5.9+, Python 3 with pip
```

It downloads the photographs once (see `fetch_data.py`; they are never committed), builds the
bench, renders every photo the way Silver renders a processed (HEIC/JPEG) capture: the same
baked 3D LUT the GPU uses, display-referred source, sRGB output. It then writes
`work/report/report.md` and contact sheets. `sweep.py` grid-searches the calibration.

Not covered: grain, halation and other spatial effects; RAW captures (scene-linear input);
night sight's multi-frame capture. Those need photographs from the phone itself.

## Measures (per photo, then averaged)

| measure | meaning | good |
|---|---|---|
| L_mean | mean CIELab lightness of the result | close to the input: night stays night |
| crushed | share of pixels at pure black (L < 2.5) | not above the input |
| clipped | share of pixels with a channel at 254+ | low |
| shadow_detail | tonal steps kept in the darkest 30%, relative to the input | ~1 |
| noise_gain | fine-detail energy in flat dark areas, relative to the input | ~1 (above: amplified noise) |
| cast | colour of near-neutral areas (Lab a/b distance from grey) | low |
| cast_vs_ref | that colour against the properly exposed reference (LOL only) | low |

## Results (December 2026)

LOL test set, 15 dim indoor photos, all detected as night; auto look picks Night 800T:

| | crushed | shadow detail | noise gain | cast vs reference |
|---|---|---|---|---|
| input | 36% | — | — | — |
| Night 800T before | 62% | 0.67 | 0.55 | 9.4 |
| auto look after | 36% | 0.97 | 1.04 | 8.8 |
| Natural, for comparison | 40% | 0.96 | 0.90 | 6.7 |

LLVIP night street set, 24 photos: 13 detected as night from the picture alone (the app also
uses the camera's scene light, which the photographs don't carry). Night 800T alone made 25% of
the pixels pure black (input 8%) and added a blue cast; adapted, the night photos keep their
shadows.

Calibration chosen: shadows +0.25, toe -0.2 (shadowDensity), contrast 0, film strength 70%,
scaled by how dark the scene is. Lifting harder (shadows +0.35, toe -0.5) brightened the dark
rooms to 1.8 times the input and doubled the noise, so it was rejected.

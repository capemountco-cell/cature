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

RAW captures, multi-frame merges and grain are covered by the RAW mode below. Not covered:
halation, Apple's RAW noise reduction (it can't run off the phone), and photographs from the
phone itself.

## Measures (per photo, then averaged)

| measure | meaning | good |
|---|---|---|
| L_mean | mean CIELab lightness of the result | close to the input: night stays night |
| crushed | share of pixels at pure black (L < 2.5) | not above the input |
| clipped | share of pixels with a channel at 254+ | low |
| shadow_detail | tonal steps kept in the darkest 30%, relative to the input | ~1 |
| noise_gain | fine-detail energy in flat dark areas, relative to the input | ~1 (above: amplified noise) |
| cast | colour of near-neutral areas (Lab a/b distance from grey) | low |
| shadow_noise | the same fine-detail energy in absolute L units | low |
| cast_vs_ref | that colour against the properly exposed reference (LOL, and Google's finished picture for RAW) | low |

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

First calibration: shadows +0.25, toe -0.2 (shadowDensity), contrast 0, film strength 70%,
scaled by how dark the scene is. Revised after comparing with finished night photographs (see
the last section): contrast +0.2, brightness +0.6. Lifting harder (shadows +0.35, toe -0.5) brightened the dark
rooms to 1.8 times the input and doubled the noise, so it was rejected.

## RAW mode: public night bursts

    python3 -I raw_prep.py <bursts> <refs> <work> [burst ...]   # decode, align, expose
    python3 -I raw_bench.py <work> <refs>                        # render and score

Ten high-ISO night bursts (ISO 439-2056) from Google's public HDR+ burst dataset
(`gs://hdrplusdata/20171106_subset`; reachable with `gsutil`, never committed): the
`payload_N00k.dng` frames of each burst, and `results_20171023/<burst>/` for the dataset's
reference frame index and Google's own finished picture.

`raw_prep.py` decodes with LibRaw: black level, demosaic, as-shot white balance and camera
matrix, with no tone curve. That is the same split of work as Silver's `RAWDecoder`. It
writes scene-linear Rec.2020 frames, aligns two neighbours to the reference by phase
correlation, and computes the scene EV from the EXIF. HDR+ under-exposes every frame on
purpose. An iPhone RAW is exposed by auto exposure, so each burst gets one gain (0.9-2.4x) that
brings it to the median brightness of Google's finished picture, and the EV is corrected by
that gain. The bench then does what the app does with a RAW: `preMatrix`, then the look LUT
with the scene shaper. It also merges the three frames with `FusionMath.merge`, and adds the
film's grain with the CPU copy of the Metal grain kernel.

What it found: the night adaptation was keyed to the picture's brightness only. Auto exposure
makes a night RAW look nearly normal (mean luma 0.15-0.33), so the adaptation stayed off and
Night 800T crushed the shadows (one burst went from 5% to 37% pure black). The adaptation now
also follows the light the camera measured. It is full strength at scene EV 2.5 and below,
off at EV 6, and the darker of the two readings wins. A sweep of that range:

| EV range | crushed | shadow detail | noise gain |
|---|---|---|---|
| off (picture only, before) | 9.7% | 0.97 | 0.86 |
| 1.5-4.5 | 8.1% | 0.99 | 0.94 |
| 2-5 | 7.2% | 0.99 | 0.96 |
| **2.5-6 (chosen)** | 6.2% | 1.00 | 0.99 |
| 3-7 | 5.6% | 1.00 | 1.00 |

Wider ranges also reach dusk scenes harder. Chosen range, all ten bursts (8 detected as night,
picked Night 800T; 2 dusk scenes at EV 5-5.6 as general):

| | crushed | shadow detail | shadow noise (L) | cast vs Google |
|---|---|---|---|---|
| plain decode (before any look) | 1.6% | 1.00 | 3.37 | 6.9 |
| Night 800T alone | 10.9% | 0.96 | 2.85 | 12.5 |
| auto look, before this change | 9.7% | 0.97 | 2.90 | 10.6 |
| auto look, single frame | 6.2% | 1.00 | 3.36 | 9.4 |
| auto look, 3-frame merge | 6.5% | 1.06 | 2.26 | 8.4 |
| auto look, 3-frame merge + grain | 6.5% | 1.06 | 2.34 | 8.4 |
| Google's finished picture (10+ frames) | 11.4% | 1.09 | 1.41 | 0 |

- The three-frame merge removes a third of the shadow noise (theory for three equal frames: 42%).
- Grain adds about 3% to the shadow texture, so at night the noise is the sensor's, not the film's.
- The remaining colour difference from Google is the film's own (Night 800T is a tungsten stock).
- The darkest burst (black sky, EV 4) still goes to 29% pure black, the same as Google's picture.

## Finished night photographs as the target

    python3 -I finished_stats.py "name=glob" ...   # tone statistics of any set of pictures
    python3 -I tone_sweep.py <work> <refs> [s,sd,c,b ...]

The tone references are:
- The six winners of Apple's 2020 Shot on iPhone Night mode challenge, from the Apple Newsroom
  article "Apple reveals the best Night mode photos shot on iPhone" (March 2020). They were
  analysed locally, and only the statistics below are kept. The pictures are the photographers'
  and Apple's, and are never committed or bundled.
- Google's HDR+ finished pictures of the same ten bursts.

The two sets come from different makers and different scenes, yet agree closely:

| | p5 | p25 | median | p75 | p95 | pure black |
|---|---|---|---|---|---|---|
| Apple Night mode winners (6) | 6.4 | 12.2 | 30.6 | 46.0 | 67.0 | 12% |
| Google HDR+ finished (10) | 4.9 | 14.8 | 30.1 | 49.2 | 68.8 | 11% |
| Silver auto look, EV-adapted, first calibration (10) | 9.0 | 16.9 | 26.6 | 39.8 | 59.9 | 5% |

(CIELab lightness percentiles. The Apple pictures are web-sized, so noise isn't compared.)

The first calibration lifted the black point, and its mid-tones and highlights stayed dim:
the film's shoulder holds lit areas down. Finished night pictures keep a deep black and put
their brightness higher up. `tone_sweep.py` scored 40 settings against Google's finished
picture of each night burst (mean distance of the five percentiles), with shadow detail as a
constraint. Each candidate was then checked on the dark rooms (LOL) and the street set:

| shadows, toe, contrast, brightness | RAW distance | RAW detail | LOL crushed (input 36%) | LOL detail | LOL noise |
|---|---|---|---|---|---|
| +0.25, -0.2, 0, 0 (first) | 6.96 | 0.97 | 36% | 0.97 | 1.04 |
| +0.25, -0.2, +0.4, +0.4 | 5.18 | 0.98 | 46% | 0.83 | 0.83 |
| +0.25, -0.2, +0.4, +0.6 | 4.65 | 0.99 | 42% | 0.87 | 0.92 |
| **+0.25, -0.2, +0.2, +0.6 (chosen)** | 4.84 | 1.00 | 34% | 0.99 | 1.15 |
| +0.25, -0.2, +0.2, +0.8 | 4.78 | 1.02 | — | — | — |

More contrast matches the finished black point better on RAW, but it crushes the dark rooms.
The chosen setting:
- On RAW, it raises the 95th percentile from 54 to 62 (night bursts only; finished pictures 67).
- It keeps shadow detail on all three sets, and on LOL it leaves less pure black than the input.
- It costs 15% more visible shadow noise on the processed sets.

The rest of the highlight gap belongs to the film's shoulder, which defines the stock, so it
was left alone.

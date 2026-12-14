#!/usr/bin/env python3
"""Prepares public RAW night bursts (Google HDR+ dataset) for NightBench's RAW mode.

  python3 -I raw_prep.py <bursts_dir> <refs_dir> <work_dir> [burst ...]

<bursts_dir>/<burst>/payload_N00k.dng are the burst frames; <refs_dir>/<burst>/ holds the
dataset's reference_frame.txt and final.jpg (Google's own finished picture).

For each burst this writes, to <work_dir>/in/, three frames as scene-linear Rec.2020 PFM files
(reference first, then two neighbours aligned to it) and a line of <work_dir>/raw_list.tsv:
  id  frame0.pfm  frame1.pfm  frame2.pfm  sceneEV  gain
Decoding is LibRaw's (black level, demosaic, as-shot white balance, camera matrix to XYZ), with
no tone curve and no brightening, the same split of work as Silver's RAW decoder. Apple's RAW
noise reduction can't run here, so frames reach the look noisier than they would on iPhone.

HDR+ deliberately under-exposes every frame and brightens after merging. An iPhone RAW is
exposed by auto exposure instead, so each burst is brought to the brightness of the
dataset's own finished picture (median luminance) by a single gain, which is recorded.
"""
import os, sys
import numpy as np
import rawpy, exifread
from PIL import Image

XYZ_TO_REC2020 = np.array([[1.7166512, -0.3556708, -0.2533663],
                           [-0.6666844, 1.6164812, 0.0157685],
                           [0.0176399, -0.0427706, 0.9421031]])

def decode(path):
    with rawpy.imread(path) as r:
        img = r.postprocess(gamma=(1, 1), no_auto_bright=True, output_bps=16, use_camera_wb=True,
                            output_color=rawpy.ColorSpace.XYZ, half_size=True)  # oriented as shot
    return (img.astype(np.float32) / 65535.0) @ XYZ_TO_REC2020.T.astype(np.float32)

def exif_ev(path):
    with open(path, "rb") as f: t = exifread.process_file(f, details=False)
    def get(suffix):
        k = next((k for k in t if k.endswith(suffix)), None)
        if k is None: return None
        v = t[k].values[0]
        return float(v.num) / float(v.den) if hasattr(v, "num") else float(v)
    iso, s, n = get("ISOSpeedRatings"), get("ExposureTime"), get("FNumber")
    if not iso or not s or not n: return None
    return float(np.log2(n * n / s) - np.log2(iso / 100))

def luma(rgb): return rgb @ np.array([0.2627, 0.6780, 0.0593], dtype=np.float32)

def shift(a, b):
    """Global translation that best maps b onto a (phase correlation on luminance)."""
    fa, fb = np.fft.rfft2(a - a.mean()), np.fft.rfft2(b - b.mean())
    c = np.fft.irfft2(fa * np.conj(fb) / (np.abs(fa * np.conj(fb)) + 1e-9), s=a.shape)
    dy, dx = np.unravel_index(np.argmax(c), c.shape)
    if dy > a.shape[0] // 2: dy -= a.shape[0]
    if dx > a.shape[1] // 2: dx -= a.shape[1]
    return int(dy), int(dx)

def write_pfm(path, rgb):
    h, w, _ = rgb.shape
    with open(path, "wb") as f:
        f.write(f"PF\n{w} {h}\n-1.0\n".encode())
        f.write(np.ascontiguousarray(rgb[::-1], dtype="<f4").tobytes())

def main():
    bursts_dir, refs_dir, work = sys.argv[1], sys.argv[2], sys.argv[3]
    names = sys.argv[4:] or sorted(os.listdir(bursts_dir))
    os.makedirs(f"{work}/in", exist_ok=True)
    rows = []
    for b in names:
        frames = sorted(f for f in os.listdir(f"{bursts_dir}/{b}") if f.startswith("payload_N") and f.endswith(".dng"))
        ref_i = int(open(f"{refs_dir}/{b}/reference_frame.txt").read().split()[0])
        if ref_i >= len(frames) or len(frames) < 3: print(f"skip {b}: not enough frames", file=sys.stderr); continue
        order = [ref_i] + [i for i in range(len(frames)) if i != ref_i][:2]
        imgs = [decode(f"{bursts_dir}/{b}/{frames[i]}") for i in order]
        ref = imgs[0]
        # Exposure anchor: the median brightness of the dataset's finished picture.
        fin = np.asarray(Image.open(f"{refs_dir}/{b}/final.jpg").convert("RGB")).astype(np.float32) / 255
        fin = np.where(fin <= 0.04045, fin / 12.92, ((fin + 0.055) / 1.055) ** 2.4)
        gain = float(np.median(luma(fin)) / max(np.median(luma(np.clip(ref, 0, None))), 1e-5))
        ev = exif_ev(f"{bursts_dir}/{b}/{frames[ref_i]}")
        paths = []
        for k, img in enumerate(imgs):
            if k > 0:
                dy, dx = shift(luma(ref), luma(img))
                img = np.roll(img, (dy, dx), axis=(0, 1))
            p = f"{work}/in/{b}__f{k}.pfm"
            write_pfm(p, img * gain)
            paths.append(p)
        # Scene EV for the classifier: the frame's settings, corrected by the brightening it needed.
        scene_ev = "" if ev is None else f"{ev - np.log2(gain):.3f}"
        rows.append("\t".join([b] + paths + [scene_ev, f"{gain:.4f}"]))
        print(f"{b}: {ref.shape[1]}x{ref.shape[0]} gain x{gain:.2f} EV {scene_ev}", file=sys.stderr)
    with open(f"{work}/raw_list.tsv", "w") as fh: fh.write("\n".join(rows) + "\n")

if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Night calibration bench: feeds photographs through Silver's real look code and scores the results.

  python3 -I bench.py <data_dir> <work_dir> [--profiles id,id,...]

<data_dir> holds sets as folders of PNG/JPEG files (e.g. lol_low/, street/), and optionally a
matching <set>_ref/ folder of properly exposed references with the same file names.
Writes <work_dir>/report.json, report.md and contact sheets.
"""
import json, os, subprocess, sys, glob
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
LONG_EDGE = 768

def srgb_to_linear(x):
    return np.where(x <= 0.04045, x / 12.92, ((x + 0.055) / 1.055) ** 2.4)

def lab(img8):
    """CIELab (D65) from 8-bit sRGB."""
    x = srgb_to_linear(img8.astype(np.float64) / 255)
    m = np.array([[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]])
    xyz = x @ m.T / np.array([0.9505, 1.0, 1.089])
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
    L = 116 * f[..., 1] - 16
    return L, 500 * (f[..., 0] - f[..., 1]), 200 * (f[..., 1] - f[..., 2])

def box3(a):
    p = np.pad(a, 1, mode="edge")
    return sum(p[1 + dy:p.shape[0] - 1 + dy, 1 + dx:p.shape[1] - 1 + dx] for dy in (-1, 0, 1) for dx in (-1, 0, 1)) / 9

def metrics(inp, out, ref=None):
    Li, ai, bi = lab(inp)
    Lo, ao, bo = lab(out)
    shadows = Li < np.percentile(Li, 30)
    # Flat dark areas: where noise, not detail, is what changes.
    hp_i, hp_o = Li - box3(Li), Lo - box3(Lo)
    grad = np.abs(box3(Li) - box3(box3(Li)))
    flat = shadows & (grad < np.percentile(grad[shadows], 50))
    def entropy(L, mask):
        h, _ = np.histogram(L[mask], bins=2000, range=(0, 100))  # 0.05 L steps: even very dark inputs have levels
        p = h[h > 0] / h.sum()
        return float(-(p * np.log2(p)).sum())
    neutral = np.hypot(ai, bi) < 12  # roughly grey things in the scene
    m = {
        "L_mean": float(Lo.mean()),
        "L_in": float(Li.mean()),
        "crushed": float((Lo < 2.5).mean()),           # share of pixels at pure black
        "crushed_in": float((Li < 2.5).mean()),
        "clipped": float((out >= 254).any(axis=-1).mean()),
        "clipped_in": float((inp >= 254).any(axis=-1).mean()),
        "shadow_detail": min(2.0, entropy(Lo, shadows) / max(0.5, entropy(Li, shadows))),  # tonal levels kept in the darkest 30%
        "noise_gain": float(hp_o[flat].std() / max(1e-6, hp_i[flat].std())),       # >1: the look makes shadow noise stronger
        "shadow_noise": float(hp_o[flat].std()),        # absolute fine-scale variation (L units) in flat shadows
        "cast": float(np.hypot(ao[neutral].mean(), bo[neutral].mean())) if neutral.any() else float("nan"),
        "cast_in": float(np.hypot(ai[neutral].mean(), bi[neutral].mean())) if neutral.any() else float("nan"),
        "cast_ab": [float(ao[neutral].mean()), float(bo[neutral].mean())] if neutral.any() else None,
    }
    if ref is not None:
        Lr, ar, br = lab(ref)
        # Colour of the scene compared with the well-exposed reference (hue of the light, not brightness).
        m["cast_vs_ref"] = float(np.hypot(ao[neutral].mean() - ar[neutral].mean(), bo[neutral].mean() - br[neutral].mean()))
        m["cast_ref"] = float(np.hypot(ar[neutral].mean(), br[neutral].mean()))
    return m

def load(path):
    im = Image.open(path).convert("RGB")
    im.thumbnail((LONG_EDGE, LONG_EDGE), Image.LANCZOS)
    return np.asarray(im)

def main():
    data, work = sys.argv[1], sys.argv[2]
    profiles = "cature.natural,cature.original,cine.night800t,cature.midnight,cature.afterhours,cine.500t"
    if "--profiles" in sys.argv: profiles = sys.argv[sys.argv.index("--profiles") + 1]
    os.makedirs(f"{work}/in", exist_ok=True); os.makedirs(f"{work}/out", exist_ok=True)
    sets = sorted(d for d in os.listdir(data) if os.path.isdir(f"{data}/{d}") and not d.endswith("_ref"))
    rows, inputs = [], {}
    for s in sets:
        for f in sorted(glob.glob(f"{data}/{s}/*")):
            if not f.lower().endswith((".png", ".jpg", ".jpeg")): continue
            key = f"{s}--{os.path.splitext(os.path.basename(f))[0]}"
            img = load(f)
            Image.fromarray(img).save(f"{work}/in/{key}.ppm")
            ref = f"{data}/{s}_ref/{os.path.basename(f)}"
            inputs[key] = (s, img, load(ref) if os.path.exists(ref) else None)
            rows.append(f"{key}\t{work}/in/{key}.ppm")
    with open(f"{work}/list.tsv", "w") as fh: fh.write("\n".join(rows) + "\n")
    exe = os.environ.get("NIGHTBENCH", f"{HERE}/.build/release/NightBench")
    env = dict(os.environ, BENCH_PROFILES=profiles)
    res = subprocess.run([exe, f"{work}/list.tsv", f"{work}/out"], capture_output=True, text=True, env=env, check=True)
    results = []
    for line in res.stdout.splitlines():
        r = json.loads(line)
        s, img, ref = inputs[r["id"]]
        r["set"] = s
        r["metrics"] = {pid: metrics(img, np.asarray(Image.open(p)), ref) for pid, p in r["files"].items()}
        results.append(r)
    json.dump(results, open(f"{work}/report.json", "w"), indent=1)
    write_report(results, work, profiles.split(","))
    contact_sheets(results, work, inputs)

def summarise(rows, key):
    v = [x for x in rows if x == x]
    return float(np.mean(v)) if v else float("nan")

def write_report(results, work, profiles):
    lines = ["# Night bench", "",
             "Mean over each set. `auto` is what auto look renders: the film it picks for the scene plus its",
             "night adaptation. The other rows are films on their own. Spatial effects (grain, halation) excluded.", ""]
    for s in sorted({r["set"] for r in results}):
        rs = [r for r in results if r["set"] == s]
        scenes, picks = {}, {}
        for r in rs:
            scenes[r["scene"]] = scenes.get(r["scene"], 0) + 1
            picks[r["auto"]] = picks.get(r["auto"], 0) + 1
        cols = ["L_mean", "crushed", "clipped", "shadow_detail", "noise_gain", "cast"]
        if "cast_vs_ref" in rs[0]["metrics"]["auto"]: cols.append("cast_vs_ref")
        lines += [f"## {s} ({len(rs)} photos)", "", f"Scenes detected: {scenes}", "", f"Auto look picked: {picks}", "",
                  "| look | " + " | ".join(cols) + " |", "|---|" + "---|" * len(cols)]
        def inval(c):
            if c in ("shadow_detail", "noise_gain", "cast_vs_ref"): return "—"
            k = "L_in" if c == "L_mean" else c + "_in"
            return f"{summarise([r['metrics']['auto'][k] for r in rs], c):.3f}"
        lines.append("| input | " + " | ".join(inval(c) for c in cols) + " |")
        for pid in ["auto"] + profiles:
            vals = [summarise([r["metrics"][pid][c] for r in rs], c) for c in cols]
            lines.append(f"| {pid} | " + " | ".join(f"{v:.3f}" for v in vals) + " |")
        lines.append("")
    open(f"{work}/report.md", "w").write("\n".join(lines))

def contact_sheets(results, work, inputs):
    for s in sorted({r["set"] for r in results}):
        rs = [r for r in results if r["set"] == s][:8]
        cols = ["input"] + list(rs[0]["files"].keys())[:4]
        w, h = 240, 180
        sheet = Image.new("RGB", (w * len(cols), h * len(rs)), (12, 12, 12))
        for y, r in enumerate(rs):
            ims = [Image.fromarray(inputs[r["id"]][1])] + [Image.open(r["files"][c]) for c in cols[1:]]
            for x, im in enumerate(ims):
                im = im.copy(); im.thumbnail((w, h)); sheet.paste(im, (x * w, y * h))
        sheet.save(f"{work}/sheet_{s}.png")

if __name__ == "__main__":
    main()

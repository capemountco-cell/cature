#!/usr/bin/env python3
"""RAW night bench: scores NightBench's RAW mode on bursts prepared by raw_prep.py.

  python3 -I raw_bench.py <work_dir> <refs_dir> [--profiles id,id]

Reads <work_dir>/raw_list.tsv, renders through NightBench (BENCH_SOURCE=raw) and writes
<work_dir>/raw_report.json, raw_report.md and raw_sheet.jpg. "before" is the linear frame shown
as is; the reference for colour is the dataset's own finished picture (final.jpg).
"""
import json, os, subprocess, sys
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bench import metrics

HERE = os.path.dirname(os.path.abspath(__file__))
COLS = ["L_mean", "crushed", "clipped", "shadow_detail", "noise_gain", "shadow_noise", "cast_vs_ref"]

def main():
    work, refs = sys.argv[1], sys.argv[2]
    profiles = "cature.natural,cine.night800t"
    if "--profiles" in sys.argv: profiles = sys.argv[sys.argv.index("--profiles") + 1]
    os.makedirs(f"{work}/out", exist_ok=True)
    exe = os.environ.get("NIGHTBENCH", f"{HERE}/.build/release/NightBench")
    env = dict(os.environ, BENCH_PROFILES=profiles, BENCH_SOURCE="raw")
    res = subprocess.run([exe, f"{work}/raw_list.tsv", f"{work}/out"], capture_output=True, text=True, env=env, check=True)
    results = []
    for line in res.stdout.splitlines():
        r = json.loads(line)
        inp = np.asarray(Image.open(r["files"]["input"]))
        ref = Image.open(f"{refs}/{r['id']}/final.jpg").convert("RGB").resize((inp.shape[1], inp.shape[0]), Image.LANCZOS)
        ref = np.asarray(ref)
        r["metrics"] = {k: metrics(inp, np.asarray(Image.open(p)), ref) for k, p in r["files"].items() if k != "input"}
        r["metrics"]["input"] = metrics(inp, inp, ref)
        r["metrics"]["google_final"] = metrics(inp, ref, ref)
        results.append(r)
    json.dump(results, open(f"{work}/raw_report.json", "w"), indent=1)
    looks = ["input", "auto", "auto_grain", "fused", "fused_grain"] + profiles.split(",") + ["google_final"]
    scenes, picks = {}, {}
    for r in results:
        scenes[r["scene"]] = scenes.get(r["scene"], 0) + 1
        picks[r["auto"]] = picks.get(r["auto"], 0) + 1
    lines = [f"# RAW night bench ({len(results)} bursts)", "", f"Scenes detected: {scenes}", "", f"Auto look picked: {picks}", "",
             "| look | " + " | ".join(COLS) + " |", "|---|" + "---|" * len(COLS)]
    for k in looks:
        vals = [float(np.nanmean([r["metrics"][k][c] for r in results])) for c in COLS]
        lines.append(f"| {k} | " + " | ".join(f"{v:.3f}" for v in vals) + " |")
    lines += ["", "| burst | scene EV | scene | pick | crushed in→auto | detail auto | noise auto→fused |", "|---|---|---|---|---|---|---|"]
    for r in results:
        m = r["metrics"]
        lines.append(f"| {r['id']} | {r['sceneEV']} | {r['scene']} | {r['auto']} | {m['input']['crushed']:.2f}→{m['auto']['crushed']:.2f} | "
                     f"{m['auto']['shadow_detail']:.2f} | {m['auto']['shadow_noise']:.2f}→{m['fused']['shadow_noise']:.2f} |")
    open(f"{work}/raw_report.md", "w").write("\n".join(lines) + "\n")
    # Contact sheet: before, auto, fused + grain, Google's finished picture.
    w, h = 300, 225
    cols = ["input", "auto", "fused_grain"]
    sheet = Image.new("RGB", (w * 4, h * len(results)), (12, 12, 12))
    for y, r in enumerate(results):
        ims = [Image.open(r["files"][c]) for c in cols] + [Image.open(f"{refs}/{r['id']}/final.jpg")]
        for x, im in enumerate(ims):
            im = im.convert("RGB"); im.thumbnail((w, h)); sheet.paste(im, (x * w, y * h))
    sheet.save(f"{work}/raw_sheet.jpg", quality=88)

if __name__ == "__main__":
    main()

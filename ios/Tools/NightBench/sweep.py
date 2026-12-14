#!/usr/bin/env python3
"""Grid search over NightCalibration with the bench. Usage: python3 -I sweep.py <sets_dir> <work_dir>"""
import itertools, json, os, subprocess, sys
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__))

def score(results):
    """Lower is better. Only photographs auto look treats as night count."""
    night = [r for r in results if r["scene"] == "night"]
    pen = []
    for r in night:
        m = r["metrics"]["auto"]
        crush = max(0.0, m["crushed"] - m["crushed_in"]) * 4          # new pure black
        detail = max(0.0, 0.9 - m["shadow_detail"]) * 2                  # lost shadow steps
        ratio = (m["L_mean"] + 1) / (m["L_in"] + 1)
        mood = max(0.0, ratio - 1.35) + max(0.0, 0.85 - ratio)           # stays a night picture
        cast = max(0.0, m.get("cast_vs_ref", 0) - r["metrics"]["cature.natural"].get("cast_vs_ref", 0)) * 0.05
        noise = max(0.0, m["noise_gain"] - 1.1)
        pen.append(crush + detail + mood + cast + noise)
    return float(np.mean(pen)), len(night)

if __name__ == "__main__":
    sets, work = sys.argv[1], sys.argv[2]
    grid = itertools.product([0.1, 0.25, 0.4], [-0.2, -0.4, -0.6], [0.0, -0.15], [0.6, 0.8], [0.0])
    out = []
    for g in grid:
        env = dict(os.environ, BENCH_NIGHT=",".join(map(str, g)))
        w = f"{work}/{'_'.join(map(str, g))}"
        subprocess.run([sys.executable, "-I", f"{HERE}/bench.py", sets, w, "--profiles", "cature.natural"], env=env, check=True, capture_output=True)
        s, n = score(json.load(open(f"{w}/report.json")))
        out.append((s, g)); print(f"{s:.4f} {g} night={n}", flush=True)
    out.sort()
    print("best", out[:5])

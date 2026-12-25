import json, os, sys
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen import edit, PROMPT, TAIL
poses = json.load(open("guides/poses.json"))
os.makedirs("raw", exist_ok=True)
jobs = []
for p in poses:
    for b in ("women", "men"):
        out = f"raw/{p['id']}-{b}.png"
        if os.path.exists(out): continue
        who = "this one figure" if p["people"] == "1" else f"these {p['people']} figures, each one the same build"
        prompt = PROMPT[b].replace("this exact figure", who) + f" The pose is called \"{p['name']}\": {p['steps']}" + TAIL
        jobs.append((f"guides-png/{p['id']}-{b}.png", out, prompt))
print(len(jobs), "to make", flush=True)
def run(j):
    r = edit(*j)
    if not r.startswith("ok"): r = edit(*j)
    return j[1], r[:160]
with ThreadPoolExecutor(5) as pool:
    for out, r in pool.map(run, jobs):
        if not r.startswith("ok"): print(out, r, flush=True)
print("done", len(os.listdir("raw")), flush=True)

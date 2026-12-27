#!/usr/bin/env python3
"""Downloads the public low-light test photographs the bench uses into <dir>/sets.

  python3 -I fetch_data.py <dir>

- lol/ + lol_ref/: the 15 test pairs of the LOL dataset (Wei et al., "Deep Retinex Decomposition
  for Low-Light Enhancement", BMVC 2018): dim indoor scenes, each with a properly exposed reference.
- street/: 24 night street photographs from the visible-light camera of LLVIP (Jia et al., ICCV
  Workshops 2021), lit by street lamps.
Both are published for research. The photographs are downloaded on demand and never committed.
"""
import io, os, sys, urllib.request

LOL = "https://huggingface.co/datasets/ishicode/low-light-dataset/resolve/main/test/{kind}/{name}.png"
LOL_NAMES = ["1", "111", "146", "179", "22", "23", "493", "547", "55", "665", "669", "748", "778", "780", "79"]
STREET = "https://huggingface.co/datasets/llizhx/low_light/resolve/main/data/visible-00000-of-00001.parquet"

def get(url):
    with urllib.request.urlopen(url, timeout=120) as r:
        return r.read()

def main():
    root = os.path.join(sys.argv[1], "sets")
    for d in ("lol", "lol_ref", "street"): os.makedirs(os.path.join(root, d), exist_ok=True)
    for n in LOL_NAMES:
        for kind, d in (("low", "lol"), ("high", "lol_ref")):
            path = os.path.join(root, d, f"{n}.png")
            if not os.path.exists(path):
                open(path, "wb").write(get(LOL.format(kind=kind, name=n)))
    import pyarrow.parquet as pq
    from PIL import Image
    rows = pq.read_table(io.BytesIO(get(STREET))).to_pylist()
    for i, r in enumerate(rows):
        Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB").save(os.path.join(root, "street", f"{i:02d}.png"))
    print(f"{len(LOL_NAMES)} LOL pairs and {len(rows)} street photographs in {root}")

if __name__ == "__main__":
    main()

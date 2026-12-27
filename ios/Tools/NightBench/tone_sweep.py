"""Night tone sweep for RAW: how close auto look's tones come to the dataset's finished pictures.

  python3 -I tone_sweep.py <work_dir> <refs_dir> [s,sd,c,b ...]

<work_dir> is a raw_prep.py output, <refs_dir> holds <burst>/final.jpg. Each setting is
"shadows,shadowDensity,contrast,brightness" (film strength stays 70%); with none given, a
36-point grid. Prints one JSON line per setting: mean distance of the CIELab lightness
percentiles (5/25/50/75/95) from the finished picture, shadow detail and pure black share,
over the bursts detected as night.
"""
import json, os, subprocess, sys, itertools, numpy as np
from PIL import Image
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from bench import lab, metrics
exe = os.environ.get('NIGHTBENCH', f'{HERE}/.build/release/NightBench')
work, refsdir = sys.argv[1], sys.argv[2]
def pct(a):
    L=lab(a)[0]; return np.percentile(L,[5,25,50,75,95]), (L<2.5).mean()
refs={}
def small(p, size=None):
    im=Image.open(p).convert('RGB')
    if size: im=im.resize(size)
    else: im.thumbnail((1024,1024))
    return np.asarray(im)
grid=list(itertools.product([0.1,0.25],[-0.2,0.0],[0.0,0.2,0.4],[0.0,0.2,0.4]))
if len(sys.argv)>3: grid=[tuple(map(float,a.split(','))) for a in sys.argv[3:]]
for s,sd,c,b in grid:
    d=f'{work}/tone'; os.makedirs(d,exist_ok=True)
    env=dict(os.environ,BENCH_SOURCE='raw',BENCH_FAST='1',BENCH_NIGHT=f'{s},{sd},{c},0.7,{b}',BENCH_PROFILES='')
    out=subprocess.run([exe,f'{work}/raw_list.tsv',d],capture_output=True,text=True,env=env,check=True).stdout
    dist=[];det=[];cr=[];P=[]
    for l in out.splitlines():
        r=json.loads(l)
        if r['scene']!='night': continue
        o=small(r['files']['auto']); i=small(r['files']['input'])
        g=small(f"{refsdir}/{r['id']}/final.jpg",(o.shape[1],o.shape[0]))
        po,co=pct(o); pg,cg=pct(g)
        dist.append(np.abs(po-pg).mean()); P.append(po); cr.append(co)
        det.append(metrics(i,o)['shadow_detail'])
    P=np.mean(P,0)
    print(json.dumps(dict(cfg=[s,sd,c,b],dist=round(float(np.mean(dist)),2),detail=round(float(np.mean(det)),3),crushed=round(float(np.mean(cr)),3),pct=[round(float(x),1) for x in P])),flush=True)
